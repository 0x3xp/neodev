return {
  {
    "stevearc/conform.nvim",
    opts = require "configs.conform",
  },

  {
    "nvim-tree/nvim-tree.lua",
    opts = {
      renderer = {
        icons = {
          padding = {
            icon = "  ",
          },
        },
      },
    },
  },

  {
    "neovim/nvim-lspconfig",
    config = function()
      require "configs.lspconfig"
    end,
  },

  -- Extend nvim-cmp with Win32 & NTAPI prototype completions
  {
    "hrsh7th/nvim-cmp",
    opts = function(_, opts)
      require("configs.win32_cmp").register()
      opts.sources = opts.sources or {}
      table.insert(opts.sources, {
        name = "winapi",
        priority = 50,
        max_item_count = 15,
      })
      return opts
    end,
  },

  {
    "nvim-treesitter/nvim-treesitter",
    opts = {
      ensure_installed = {
        "vim",
        "lua",
        "vimdoc",
        "html",
        "css",
        "c",
        "cpp",
        "rust",
        "asm",
        "bash",
        "python",
        "make",
        "cmake",
        "json",
        "toml",
        "yaml",
        "markdown",
        "markdown_inline",
      },
    },
  },

  -- Debugging support for low-level development (C, C++, Rust, ASM)
  {
    "mfussenegger/nvim-dap",
    config = function()
      require "configs.dap"
    end,
  },

  {
    "rcarriga/nvim-dap-ui",
    dependencies = { "mfussenegger/nvim-dap", "nvim-neotest/nvim-nio" },
    config = function()
      -- Already configured with custom layouts in configs.dap
    end,
  },

  {
    "nvim-neotest/nvim-nio",
    lazy = true,
  },

  {
    "theHamsta/nvim-dap-virtual-text",
    dependencies = { "mfussenegger/nvim-dap" },
    config = function()
      require("nvim-dap-virtual-text").setup {
        commented = true,
      }
    end,
  },
}
