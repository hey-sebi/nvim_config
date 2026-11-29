return {
  {
    "LazyVim/LazyVim",
    keys = {
      -- Exit terminal insert mode
      {
        "<C-x>",
        [[<C-\><C-n>]],
        mode = "t",
        desc = "Exit terminal insert mode",
      },
      -- Terminal split navigation
      { "<C-h>", [[<C-\><C-n><C-w>h]], mode = "t", desc = "Terminal: window left" },
      { "<C-j>", [[<C-\><C-n><C-w>j]], mode = "t", desc = "Terminal: window down" },
      { "<C-k>", [[<C-\><C-n><C-w>k]], mode = "t", desc = "Terminal: window up" },
      { "<C-l>", [[<C-\><C-n><C-w>l]], mode = "t", desc = "Terminal: window right" },
      -- Send raw line feed (LF / 0x0a) without triggering <C-j> window nav
      {
        "<S-CR>",
        function()
          vim.api.nvim_chan_send(vim.bo.channel, "\n")
        end,
        mode = "t",
        desc = "Terminal: send line feed",
      },
    },
  },
}

