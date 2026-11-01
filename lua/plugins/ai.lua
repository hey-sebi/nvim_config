--- Helper function to resolve Claude Agent ACP using the 64-bit Node environment
--- without altering the system's default 32-bit Node setup used by LogOS.
local function get_claude_acp_config()
  local fnm_x64_dir = vim.fn.expand("~/AppData/Roaming/fnm/node-versions/v22.23.2/installation")
  local claude_cmd = fnm_x64_dir .. "\\claude-agent-acp.cmd"

  if vim.fn.filereadable(claude_cmd) == 1 then
    return {
      name = "Claude Agent ACP",
      command = claude_cmd,
      args = {},
      env = {
        PATH = fnm_x64_dir .. ";" .. (vim.fn.getenv("PATH") or ""),
      },
    }
  end

  local claude_path = vim.fn.exepath("claude-agent-acp")
  if claude_path ~= "" then
    return {
      name = "Claude Agent ACP",
      command = claude_path,
      args = {},
    }
  end

  return {
    name = "Claude Agent ACP",
    command = "claude-agent-acp",
    args = {},
  }
end

local claude_acp = get_claude_acp_config()

--- Helper function to toggle AI CLI terminals using Snacks.terminal
local function toggle_ai_terminal(cmd, term_id)
  local root = vim.fs.root(0, { ".git", "package.json", "Cargo.toml" }) or vim.uv.cwd()
  local bin = vim.fn.exepath(cmd)
  if bin == "" then
    bin = cmd
  end
  require("snacks").terminal.toggle(bin, {
    id = term_id,
    cwd = root,
    win = {
      style = "terminal",
      width = 0.85,
      height = 0.85,
      border = "rounded",
    },
  })
end

return {
  {
    "carlos-algms/agentic.nvim",
    dependencies = { "nvim-lua/plenary.nvim", "MunifTanjim/nui.nvim" },
    opts = {
      provider = "claude-agent-acp",
      acp_providers = {
        ["claude-agent-acp"] = claude_acp,
      },
      file_picker = {
        auto_trigger = false,
      },
      slash_commands = {
        auto_trigger = false,
      },
      -- Integrated documentation preferences
      instructions = "Always document code. Use Doxygen for C++ and JSDoc/TSDoc for JS/TS.",
    },
    config = function(_, opts)
      require("agentic").setup(opts)

      vim.api.nvim_create_autocmd("FileType", {
        pattern = "AgenticInput",
        callback = function(args)
          vim.keymap.set({ "n", "i" }, "<C-f>", function()
            local Snacks = require("snacks")
            local target_win = vim.api.nvim_get_current_win()
            local target_buf = vim.api.nvim_get_current_buf()
            local col = vim.api.nvim_win_get_cursor(0)[2]
            local line = vim.api.nvim_get_current_line()
            -- Check if '@' was already typed right before the cursor
            local has_at = col > 0 and line:sub(col, col) == "@"

            Snacks.picker.files({
              main = { current = true },
              confirm = function(picker, item)
                local items = picker:selected({ fallback = true })
                if #items == 0 and item then
                  items = { item }
                end
                picker:close()

                if #items == 0 then
                  return
                end

                local refs = {}
                for i, it in ipairs(items) do
                  local file = Snacks.picker.util.path(it) or it.file or it.text
                  if file then
                    local rel = vim.fn.fnamemodify(file, ":."):gsub("\\", "/")
                    if i == 1 and has_at then
                      table.insert(refs, rel)
                    else
                      table.insert(refs, "@" .. rel)
                    end
                  end
                end

                if #refs > 0 then
                  local text = table.concat(refs, " ") .. " "
                  vim.schedule(function()
                    if vim.api.nvim_win_is_valid(target_win) then
                      vim.api.nvim_set_current_win(target_win)
                    end
                    if vim.api.nvim_get_current_buf() == target_buf then
                      vim.api.nvim_put({ text }, "c", true, true)
                      vim.cmd("startinsert!")
                    end
                  end)
                end
              end,
            })
          end, { buffer = args.buf, desc = "Fuzzy find file into Agentic prompt" })
        end,
      })
    end,
    keys = {
      {
        "<leader>aa",
        function()
          require("agentic").toggle()
        end,
        desc = "Toggle Agentic AI",
      },
      {
        "<leader>as",
        function()
          require("agentic").new_session()
        end,
        desc = "New AI Session",
      },
      {
        "<leader>ar",
        function()
          require("agentic").restore_session()
        end,
        desc = "Restore Session",
      },
      {
        "<leader>ap",
        function()
          require("agentic").switch_provider()
        end,
        desc = "Switch AI Provider",
      },
      {
        "<leader>ag",
        function()
          toggle_ai_terminal("agy", "agy_ai_terminal")
        end,
        desc = "Antigravity CLI (Terminal)",
      },
      {
        "<leader>ac",
        function()
          toggle_ai_terminal("claude", "claude_ai_terminal")
        end,
        desc = "Claude Code CLI (Terminal)",
      },
    },
  },
}
