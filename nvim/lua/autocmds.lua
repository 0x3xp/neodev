require "nvchad.autocmds"

-- Provide :LspInfo alias globally to :checkhealth vim.lsp
vim.api.nvim_create_user_command("LspInfo", "checkhealth vim.lsp", { desc = "Check LSP status and active clients" })

-- Register Windows security research commands & Win32 clangd auto-detection
require("configs.win32").setup()
