-- Windows security research & MinGW-w64 clangd integration for NeoDev.
local M = {}

local WIN_TARGETS = {
  x64 = "x86_64-w64-mingw32",
  x86 = "i686-w64-mingw32",
  linux = "linux",
}

-- Global default override ("x86_64-w64-mingw32", "i686-w64-mingw32", "linux", or nil for auto)
M.forced_target = nil
M.root_targets = {}

local WIN_HEADERS = {
  "windows.h",
  "winsock2.h",
  "ws2tcpip.h",
  "winternl.h",
  "ntstatus.h",
  "tlhelp32.h",
  "winhttp.h",
  "wininet.h",
  "dbghelp.h",
  "psapi.h",
  "wincrypt.h",
  "bcrypt.h",
  "shellapi.h",
  "shlwapi.h",
  "shlobj.h",
  "winuser.h",
  "winbase.h",
  "memoryapi.h",
  "processthreadsapi.h",
  "securitybaseapi.h",
  "libloaderapi.h",
  "dpapi.h",
  "aclapi.h",
  "wtsapi32.h",
  "iphlpapi.h",
  "sddl.h",
  "ntsecapi.h",
  "winreg.h",
  "winsvc.h",
  "amsi.h",
  "evntprov.h",
  "winnt.h",
  "windef.h",
  "unknwn.h",
  "combaseapi.h",
}

local WIN_HEADER_SET = {}
for _, h in ipairs(WIN_HEADERS) do
  WIN_HEADER_SET[h] = true
end

--- Scan the top of a buffer for Windows SDK / MinGW #include directives.
---@param bufnr integer
---@return boolean
function M.buffer_has_win_headers(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, 120, false)
  for _, line in ipairs(lines) do
    local inc = line:match('^%s*#%s*include%s*[<"]([^>"]+)[>"]')
    if inc then
      local norm = inc:lower():gsub("\\", "/")
      if WIN_HEADER_SET[norm] or norm:match("^win") or norm:match("^nt") then
        return true
      end
    end
  end
  return false
end

--- Check whether a workspace root already manages its own clangd flags.
---@param root string|nil
---@return boolean
function M.has_project_clangd_config(root)
  if not root or root == "" then
    return false
  end
  local markers = { ".clangd", "compile_commands.json", "compile_flags.txt" }
  for _, m in ipairs(markers) do
    if vim.uv.fs_stat(root .. "/" .. m) then
      return true
    end
  end
  return false
end

--- Determine active clangd target for a root_dir and buffer.
---@param root string|nil
---@param bufnr integer|nil
---@return string|nil
function M.resolve_target(root, bufnr)
  local override = (root and M.root_targets[root]) or M.forced_target
  if override == "linux" then
    return nil
  elseif override then
    return override
  end

  if bufnr and M.buffer_has_win_headers(bufnr) then
    return WIN_TARGETS.x64
  end
  return nil
end

--- Restart clangd clients attached to a buffer (or all active clangd clients).
---@param bufnr integer|nil
function M.restart_clangd(bufnr)
  local clients = vim.lsp.get_clients { name = "clangd", bufnr = bufnr }
  if #clients == 0 then
    clients = vim.lsp.get_clients { name = "clangd" }
  end
  if #clients == 0 then
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
      vim.cmd "doautocmd FileType"
    end
    return
  end

  local affected_bufs = {}
  for _, client in ipairs(clients) do
    for b, _ in pairs(client.attached_buffers or {}) do
      if vim.api.nvim_buf_is_valid(b) then
        affected_bufs[b] = true
      end
    end
    client:stop(true)
  end

  vim.defer_fn(function()
    for b, _ in pairs(affected_bufs) do
      if vim.api.nvim_buf_is_valid(b) then
        vim.api.nvim_buf_call(b, function()
          vim.cmd "doautocmd FileType"
        end)
      end
    end
  end, 180)
end

--- Set or cycle the clangd target (x64 MinGW, x86 MinGW, or native Linux).
---@param mode string|nil "x64"|"x86"|"linux"|nil
function M.set_target(mode)
  local bufnr = vim.api.nvim_get_current_buf()
  local clients = vim.lsp.get_clients { name = "clangd", bufnr = bufnr }
  local root = (#clients > 0 and clients[1].config.root_dir)
    or vim.fs.root(bufnr, { ".clangd", "compile_commands.json", ".git" })
    or vim.fn.getcwd()

  local target
  if mode and WIN_TARGETS[mode] then
    target = WIN_TARGETS[mode]
  elseif mode == "x86_64-w64-mingw32" or mode == "i686-w64-mingw32" then
    target = mode
  else
    local current = M.resolve_target(root, bufnr)
    if not current then
      target = WIN_TARGETS.x64
    elseif current == WIN_TARGETS.x64 then
      target = WIN_TARGETS.x86
    else
      target = WIN_TARGETS.linux
    end
  end

  M.root_targets[root] = target
  M.forced_target = target
  M.restart_clangd(bufnr)

  local label = target == "linux" and "native Linux" or target
  vim.notify("clangd target set to: " .. label, vim.log.levels.INFO)
end

--- Generate a .clangd file in project root for MinGW-w64 cross-compilation.
---@param arch string|nil "x64"|"x86"
function M.write_clangd_file(arch)
  local target = (arch == "x86") and WIN_TARGETS.x86 or WIN_TARGETS.x64
  local bufnr = vim.api.nvim_get_current_buf()
  local buf_path = vim.api.nvim_buf_get_name(bufnr)
  local root = vim.fs.root(bufnr, { ".clangd", "compile_commands.json", ".git" })
    or (buf_path ~= "" and vim.fn.fnamemodify(buf_path, ":h"))
    or vim.fn.getcwd()

  local dest = root .. "/.clangd"
  local content = table.concat({
    "CompileFlags:",
    "  Add:",
    "    - -target",
    "    - " .. target,
    "    - -D_WIN32_WINNT=0x0A00",
    "",
  }, "\n")

  local f, err = io.open(dest, "w")
  if not f then
    vim.notify("Failed to write " .. dest .. ": " .. tostring(err), vim.log.levels.ERROR)
    return
  end
  f:write(content)
  f:close()

  M.root_targets[root] = nil
  M.restart_clangd(bufnr)
  vim.notify("Created " .. dest .. " (" .. target .. ") and restarted clangd", vim.log.levels.INFO)
end

--- Open a Telescope picker for all Win32 & NTAPI prototypes + security notes.
---@param initial_query string|nil
function M.open_api_picker(initial_query)
  local ok_tel, pickers = pcall(require, "telescope.pickers")
  if not ok_tel then
    vim.notify("Telescope is required for :WinAPI", vim.log.levels.WARN)
    return
  end

  local finders = require "telescope.finders"
  local conf = require("telescope.config").values
  local previewers = require "telescope.previewers"
  local actions = require "telescope.actions"
  local action_state = require "telescope.actions.state"
  local win32_cmp = require "configs.win32_cmp"

  local entries = win32_cmp.get_entries()

  pickers
    .new({}, {
      prompt_title = "Win32 / NTAPI Prototype Reference (<CR> call | <C-t> typedef)",
      default_text = initial_query or "",
      finder = finders.new_table {
        results = entries,
        entry_maker = function(entry)
          local tag = entry.dll or entry.hdr or entry.tag
          local display = string.format("%-32s  [%s] %s", entry.name, entry.tag, tag)
          return {
            value = entry,
            display = display,
            ordinal = entry.name .. " " .. (entry.dll or "") .. " " .. (entry.hdr or "") .. " " .. (entry.desc or ""),
          }
        end,
      },
      sorter = conf.generic_sorter {},
      previewer = previewers.new_buffer_previewer {
        title = "API Prototype & Security Notes",
        define_preview = function(self, entry)
          local md = win32_cmp.format_docs(entry.value)
          vim.api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, vim.split(md, "\n"))
          vim.bo[self.state.bufnr].filetype = "markdown"
        end,
      },
      attach_mappings = function(prompt_bufnr, map)
        local function insert_text(text)
          actions.close(prompt_bufnr)
          vim.api.nvim_put({ text }, "c", true, true)
        end

        actions.select_default:replace(function()
          local sel = action_state.get_selected_entry()
          if sel and sel.value then
            local e = sel.value
            insert_text(string.format("%s(%s)", e.name, e.params or ""))
          end
        end)

        map({ "i", "n" }, "<C-t>", function()
          local sel = action_state.get_selected_entry()
          if sel and sel.value then
            insert_text(win32_cmp.build_typedef(sel.value))
          end
        end)

        return true
      end,
    })
    :find()
end

--- Apply MinGW-w64 fallbackFlags in clangd before_init if no project compile DB/.clangd exists.
---@param params table
---@param config table
function M.on_clangd_before_init(params, config)
  local root = config.root_dir
  if M.has_project_clangd_config(root) then
    config._neodev_win32_target = nil
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local target = M.resolve_target(root, bufnr)
  if target then
    params.initializationOptions = vim.tbl_extend("force", config.init_options or {}, {
      fallbackFlags = { "-target", target },
    })
    config._neodev_win32_target = target
  else
    params.initializationOptions = vim.tbl_extend("force", config.init_options or {}, {})
    config._neodev_win32_target = nil
  end
end

local did_setup = false

--- Setup autocmds and user commands for Windows security research workflow.
function M.setup()
  if did_setup then
    return
  end
  did_setup = true
  local group = vim.api.nvim_create_augroup("NeoDevWin32", { clear = true })

  -- If user adds #include <windows.h> to a fresh file and saves while clangd is in Linux mode,
  -- automatically switch clangd to x86_64-w64-mingw32 when no .clangd/compile_commands.json exists.
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = { "*.c", "*.h", "*.cpp", "*.hpp", "*.cc", "*.cxx" },
    callback = function(ev)
      if M.forced_target then
        return
      end
      if not M.buffer_has_win_headers(ev.buf) then
        return
      end
      local clients = vim.lsp.get_clients { name = "clangd", bufnr = ev.buf }
      if #clients == 0 then
        return
      end
      local client = clients[1]
      local root = client.config.root_dir
      if M.has_project_clangd_config(root) then
        return
      end
      local active_target = client.config._neodev_win32_target
      if not active_target then
        M.restart_clangd(ev.buf)
        vim.notify("Win32 headers detected — switched clangd to x86_64-w64-mingw32", vim.log.levels.INFO)
      end
    end,
  })

  vim.api.nvim_create_user_command("Win32Target", function(opts)
    local arg = opts.args ~= "" and opts.args or nil
    M.set_target(arg)
  end, {
    nargs = "?",
    complete = function()
      return { "x64", "x86", "linux" }
    end,
    desc = "Switch/cycle clangd target (x64 MinGW, x86 MinGW, or Linux)",
  })

  vim.api.nvim_create_user_command("Win32Clangd", function(opts)
    local arg = opts.args ~= "" and opts.args or "x64"
    M.write_clangd_file(arg)
  end, {
    nargs = "?",
    complete = function()
      return { "x64", "x86" }
    end,
    desc = "Create .clangd for MinGW-w64 in project root",
  })

  vim.api.nvim_create_user_command("WinAPI", function(opts)
    M.open_api_picker(opts.args ~= "" and opts.args or nil)
  end, {
    nargs = "?",
    desc = "Search Win32 & NTAPI prototypes and security notes",
  })
end

return M
