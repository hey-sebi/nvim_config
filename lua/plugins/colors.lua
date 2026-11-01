return {
  -- Configure LazyVim active colorscheme
  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = "catppuccin-mocha",
    },
  },

  -- Kanagawa theme configuration (lazy loaded)
  {
    "rebelot/kanagawa.nvim",
    lazy = true,
    cond = not vim.g.vscode,
    priority = 1000,
    opts = {
      theme = "wave",
      overrides = function(colors)
        local palette = colors.palette
        return {
          -- In C++, macros (e.g. LOG_INFO) default to waveRed (#E46876), looking like errors.
          -- Map them to crystalBlue (#7E9CD8) to match functions/calls as in VS Code:
          Macro = { fg = palette.crystalBlue },
          ["@lsp.type.macro"] = { fg = palette.crystalBlue },
          ["@function.macro"] = { fg = palette.crystalBlue },
          ["@constant.macro"] = { fg = palette.crystalBlue },

          -- Remove the brighter gutter background band (#2A2A37) so the gutter blends seamlessly (like VS Code):
          LineNr = { bg = "none" },
          CursorLineNr = { bg = "none" },
          SignColumn = { bg = "none" },
          FoldColumn = { bg = "none" },

          -- Strip the legacy gutter background (#2A2A37) from all signs:
          DiagnosticSignError = { bg = "none" },
          DiagnosticSignWarn = { bg = "none" },
          DiagnosticSignInfo = { bg = "none" },
          DiagnosticSignHint = { bg = "none" },
          GitSignsAdd = { bg = "none" },
          GitSignsChange = { bg = "none" },
          GitSignsDelete = { bg = "none" },
          MiniDiffSignAdd = { bg = "none" },
          MiniDiffSignChange = { bg = "none" },
          MiniDiffSignDelete = { bg = "none" },

          -- Seamless floating windows & command mode popups:
          -- (Noice links its popup borders to DiagnosticSign*, which previously injected #2A2A37 around the input field)
          NormalFloat = { bg = "none" },
          FloatBorder = { bg = "none" },
          FloatTitle = { bg = "none" },
          NoiceCmdlinePopup = { bg = "none" },
          NoiceCmdlinePopupBorder = { bg = "none" },
          NoiceCmdlinePopupBorderCmdline = { bg = "none" },
          NoiceCmdlinePopupBorderSearch = { bg = "none" },
          NoiceCmdlinePopupBorderFilter = { bg = "none" },
          NoiceCmdlinePopupBorderHelp = { bg = "none" },
          NoiceCmdlinePopupBorderIncRename = { bg = "none" },
          NoiceCmdlinePopupBorderInput = { bg = "none" },
          NoiceCmdlinePopupBorderLua = { bg = "none" },
          NoiceCmdlinePopupTitle = { bg = "none" },
          NoiceCmdlineIcon = { bg = "none" },
          NoiceCmdlineIconSearch = { bg = "none" },
          NoiceConfirm = { bg = "none" },
          NoiceConfirmBorder = { bg = "none" },
        }
      end,
      background = {
        dark = "wave",
        light = "lotus",
      },
    },
  },

  -- Catppuccin theme configuration
  {
    "catppuccin/nvim",
    name = "catppuccin",
    cond = not vim.g.vscode,
    priority = 1000,
    opts = {
      flavour = "mocha", -- latte, frappe, macchiato, mocha
      background = {
        light = "latte",
        dark = "mocha",
      },
      transparent_background = false,
      show_end_of_buffer = false,
      term_colors = true,
      dim_inactive = {
        enabled = false,
      },
      no_italic = true,
      styles = {
        comments = {},
        conditionals = {},
        loops = {},
        functions = {},
        keywords = {},
        strings = {},
        variables = {},
        numbers = {},
        booleans = {},
        properties = {},
        types = {},
        operators = {},
      },
      color_overrides = {},
      custom_highlights = function(colors)
        return {
          -- Place custom highlight overrides here
        }
      end,
      integrations = {
        cmp = true,
        gitsigns = true,
        nvimtree = true,
        treesitter = true,
        notify = true,
        mini = {
          enabled = true,
        },
      },
    },
  },

  -- Tokyo Night theme configuration
  {
    "folke/tokyonight.nvim",
    cond = not vim.g.vscode,
    opts = {
      style = "storm",
      styles = {
        comments = { italic = false },
        keywords = { italic = false },
      },
      on_highlights = function(hl, c)
        local lavender_gray = "#9aa5ce"
        local orange = "#ff9e64"
        -- ----------------------------------------------
        -- line numbers
        -- ----------------------------------------------
        hl.LineNrAbove = { fg = lavender_gray }
        hl.LineNrBelow = { fg = lavender_gray }
        -- when relativenumber = off
        hl.LineNr = { fg = lavender_gray }
        hl.CursorLineNr = { fg = orange, bold = true }

        -- ----------------------------------------------
        -- comments with higher contrast
        -- ----------------------------------------------
        hl.Comment = { fg = lavender_gray, italic = false }
      end,
    },
  },
}
