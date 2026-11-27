-- Custom nvim-cmp source providing Win32 & Undocumented NTAPI prototypes,
-- DLL/header metadata, security notes, and parameter placeholders.
local M = {}

local cached_entries = nil
local cached_by_name = nil

local ALLOWED_FILETYPES = {
  c = true,
  cpp = true,
  objc = true,
  objcpp = true,
  rust = true,
  asm = true,
  nasm = true,
  python = true,
}

--- Split a C parameter list at top-level commas (preserving nested parens).
---@param params string
---@return string[]
local function split_params(params)
  local out = {}
  if not params or params == "" or params == "VOID" or params == "void" then
    return out
  end
  local depth = 0
  local start = 1
  for i = 1, #params do
    local ch = params:sub(i, i)
    if ch == "(" then
      depth = depth + 1
    elseif ch == ")" then
      depth = math.max(0, depth - 1)
    elseif ch == "," and depth == 0 then
      local part = vim.trim(params:sub(start, i - 1))
      if part ~= "" then
        table.insert(out, part)
      end
      start = i + 1
    end
  end
  local tail = vim.trim(params:sub(start))
  if tail ~= "" then
    table.insert(out, tail)
  end
  return out
end

--- Escape characters significant to LuaSnip/LSP snippets.
---@param s string
---@return string
local function escape_snippet(s)
  return (s:gsub("[\\$}]", "\\%1"))
end

--- Build a LuaSnip-compatible call snippet for a Win32/NTAPI function.
---@param name string
---@param params string
---@return string
function M.build_snippet(name, params)
  local parts = split_params(params)
  if #parts == 0 then
    return name .. "()"
  end
  local placeholders = {}
  for idx, p in ipairs(parts) do
    table.insert(placeholders, string.format("${%d:%s}", idx, escape_snippet(p)))
  end
  return name .. "(" .. table.concat(placeholders, ", ") .. ")"
end

--- Build a dynamic C typedef declaration for GetProcAddress resolution.
---@param entry table
---@return string
function M.build_typedef(entry)
  local ret = entry.ret:gsub("%s+WINAPI$", ""):gsub("%s+WSAAPI$", ""):gsub("%s+NTAPI$", "")
  local cc = entry.tag == "NTAPI" and "NTAPI" or "WINAPI"
  local params = (entry.params and entry.params ~= "") and entry.params or "VOID"
  return string.format("typedef %s (%s *fn_%s)(%s);", ret, cc, entry.name, params)
end

--- Format rich Markdown documentation for cmp / Telescope previewers.
---@param entry table
---@return string
function M.format_docs(entry)
  local proto = string.format("%s %s(%s);", entry.ret, entry.name, entry.params or "")
  local lines = {
    "```c",
    proto,
    "```",
  }

  local meta = {}
  if entry.hdr and entry.hdr ~= "" then
    table.insert(meta, "**Header:** `" .. entry.hdr .. "`")
  end
  if entry.dll and entry.dll ~= "" then
    table.insert(meta, "**DLL:** `" .. entry.dll .. "`")
  end
  if entry.lib and entry.lib ~= "" then
    table.insert(meta, "**Link:** `" .. entry.lib .. "`")
  end
  if #meta > 0 then
    table.insert(lines, "")
    table.insert(lines, table.concat(meta, " | "))
  end

  if entry.desc and entry.desc ~= "" then
    table.insert(lines, "")
    table.insert(lines, entry.desc)
  end

  if entry.tag == "NTAPI" or entry.dll then
    table.insert(lines, "")
    table.insert(lines, "**Dynamic typedef:**")
    table.insert(lines, "```c")
    table.insert(lines, M.build_typedef(entry))
    table.insert(lines, "```")
  end

  return table.concat(lines, "\n")
end

--- Lazy-load and merge curated security APIs with MinGW-w64 index.
---@return table[], table<string, table>
function M.get_entries()
  if cached_entries then
    return cached_entries, cached_by_name
  end

  local by_name = {}
  local entries = {}

  local ok_sec, sec_list = pcall(require, "configs.win32_sec_apis")
  if ok_sec and type(sec_list) == "table" then
    for _, item in ipairs(sec_list) do
      local e = {
        name = item.name,
        ret = item.ret,
        params = item.params,
        hdr = item.hdr,
        dll = item.dll,
        lib = item.lib,
        tag = item.tag or "WinAPI",
        desc = item.desc,
        priority = 2,
      }
      by_name[e.name] = e
      table.insert(entries, e)
    end
  end

  local ok_idx, idx_list = pcall(require, "configs.win32_index")
  if ok_idx and type(idx_list) == "table" then
    for _, row in ipairs(idx_list) do
      local name = row[1]
      if not by_name[name] then
        local e = {
          name = name,
          ret = row[2],
          params = row[3],
          hdr = row[4],
          tag = "WinAPI",
          priority = 1,
        }
        by_name[name] = e
        table.insert(entries, e)
      end
    end
  end

  -- Sort curated high-priority APIs first, then alphabetically
  table.sort(entries, function(a, b)
    if a.priority ~= b.priority then
      return a.priority > b.priority
    end
    return a.name < b.name
  end)

  cached_entries = entries
  cached_by_name = by_name
  return cached_entries, cached_by_name
end

local source = {}

function source.new()
  return setmetatable({}, { __index = source })
end

function source:get_debug_name()
  return "winapi"
end

function source:is_available()
  return ALLOWED_FILETYPES[vim.bo.filetype] == true
end

function source:get_keyword_pattern()
  return [[\k\+]]
end

function source:complete(params, callback)
  local before = params.context.cursor_before_line or ""
  local prefix = before:match("([%w_]+)$") or ""

  -- Avoid noisy popups on 0-1 char inputs unless manually triggered
  local cmp = require "cmp"
  local is_manual = params.context.option
    and params.context.option.reason == cmp.ContextReason.Manual
  if #prefix < 2 and not is_manual then
    callback { items = {}, isIncomplete = true }
    return
  end

  local ft = vim.bo.filetype
  local is_asm = (ft == "asm" or ft == "nasm")
  local after = params.context.cursor_after_line or ""
  local has_paren_after = after:match("^%s*%(") ~= nil

  local lower_prefix = prefix:lower()
  local entries = M.get_entries()
  local items = {}
  local max_items = 25

  -- Pass 1: prefix matches; Pass 2 (if < max_items and >= 3 chars): substring matches
  local seen = {}
  for _, e in ipairs(entries) do
    if #items >= max_items then
      break
    end
    if e.name:lower():sub(1, #lower_prefix) == lower_prefix then
      seen[e.name] = true
      table.insert(items, e)
    end
  end

  if #items < max_items and #lower_prefix >= 3 then
    for _, e in ipairs(entries) do
      if #items >= max_items then
        break
      end
      if not seen[e.name] and e.name:lower():find(lower_prefix, 1, true) then
        seen[e.name] = true
        table.insert(items, e)
      end
    end
  end

  local lsp_items = {}
  for _, e in ipairs(items) do
    local proto_short = string.format("(%s) -> %s", e.params or "", e.ret)
    if #proto_short > 60 then
      proto_short = proto_short:sub(1, 57) .. "..."
    end

    local use_snippet = (not is_asm) and (not has_paren_after)
    local insert_text = use_snippet and M.build_snippet(e.name, e.params) or e.name

    table.insert(lsp_items, {
      label = e.name,
      kind = cmp.lsp.CompletionItemKind.Function,
      detail = string.format("[%s] %s %s(%s)", e.tag, e.ret, e.name, e.params or ""),
      labelDetails = {
        detail = " " .. proto_short,
        description = e.dll or e.hdr or e.tag,
      },
      insertText = insert_text,
      insertTextFormat = use_snippet and 2 or 1,
      documentation = {
        kind = "markdown",
        value = M.format_docs(e),
      },
      filterText = e.name,
    })
  end

  callback {
    items = lsp_items,
    isIncomplete = #prefix < 4,
  }
end

function M.register()
  local ok, cmp = pcall(require, "cmp")
  if ok then
    cmp.register_source("winapi", source.new())
  end
end

return M
