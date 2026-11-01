return {
  "stevearc/overseer.nvim",
  cond = not vim.g.vscode,

  init = function()
    -- Make OverseerForm buffers easy to submit in both normal and insert mode
    vim.api.nvim_create_autocmd("FileType", {
      pattern = "OverseerForm",
      desc = "Easy submit and enum navigation for Overseer parameter forms",
      callback = function(event)
        vim.keymap.set("n", "<CR>", "<cmd>w<cr>", { buffer = event.buf, desc = "Submit form" })
        vim.keymap.set({ "n", "i" }, "<C-s>", "<cmd>w<cr>", { buffer = event.buf, desc = "Submit form" })

        -- Cycle through choices on enum fields
        local function cycle_choice(direction)
          local ok, choices = pcall(vim.api.nvim_buf_get_var, event.buf, "overseer_choices")
          if not ok or not choices or #choices == 0 then
            return
          end
          local current_line = vim.api.nvim_get_current_line()
          local current_idx = nil
          for idx, choice in ipairs(choices) do
            if choice == current_line then
              current_idx = idx
              break
            end
          end
          local next_idx = 1
          if current_idx then
            next_idx = ((current_idx - 1 + direction) % #choices) + 1
          end
          vim.api.nvim_set_current_line(choices[next_idx])
        end

        vim.keymap.set({ "n", "i" }, "<C-n>", function()
          cycle_choice(1)
        end, { buffer = event.buf, desc = "Next choice" })
        vim.keymap.set({ "n", "i" }, "<C-p>", function()
          cycle_choice(-1)
        end, { buffer = event.buf, desc = "Previous choice" })
      end,
    })
  end,

  -- ----------------------------------------------------------------
  -- Behavior customization
  -- ----------------------------------------------------------------
  opts = function(_, opts)
    opts = opts or {}
    opts.disable_template_modules = {}
    opts.templates = {
      "builtin.cargo",
      "builtin.make",
      "builtin.just",
      "builtin.npm",
      "builtin.shell",
      "user.cmake_presets",
      "vscode",
    }
    opts.component_aliases = opts.component_aliases or {}

    -- Default components applied to all tasks (adds on_start_notify for UI feedback on launch)
    opts.component_aliases.default = {
      "on_exit_set_status",
      "on_complete_notify",
      { "on_complete_dispose", require_view = { "SUCCESS", "FAILURE" } },
      "on_start_notify",
    }

    -- Tasks coming from .vscode/tasks.json use the "default_vscode" alias
    opts.component_aliases.default_vscode = {
      "default",
      "on_result_diagnostics",
      { "on_result_diagnostics_quickfix", open = false },
      {
        "open_output",
        direction = "dock", -- bottom dock next to task list
        on_start = "always", -- open as soon as the task starts
        focus = false, -- focus output or not?
      },
    }

    return opts
  end,

  config = function(_, opts)
    require("overseer").setup(opts)

    local overseer = require("overseer")

    -- Hook for VS Code tasks:
    -- 1. Prevent Trouble from opening the 50% bottom split on compilation failure
    -- 2. Populate quickfix list silently without auto-opening a window
    -- 3. If no problemMatcher is configured in tasks.json, fallback to on_output_quickfix using errorformat
    overseer.add_template_hook({ module = "^vscode$" }, function(task_defn, util)
      util.remove_component(task_defn, "on_result_diagnostics_trouble")

      util.remove_component(task_defn, "on_result_diagnostics_quickfix")
      util.add_component(task_defn, { "on_result_diagnostics_quickfix", open = false })

      if not util.has_component(task_defn, "on_output_parse") then
        util.add_component(task_defn, { "on_output_quickfix", open = false, set_diagnostics = true })
      end
    end)

    -- Patch overseer.form.utils.open_form_win to safely close the floating window
    -- even if task startup (e.g. open_output dock) closed or invalidated winid first.
    local form_utils = require("overseer.form.utils")
    local orig_open_form_win = form_utils.open_form_win
    form_utils.open_form_win = function(bufnr, form_opts)
      local cleanup, layout = orig_open_form_win(bufnr, form_opts)
      local safe_cleanup = function()
        pcall(cleanup)
      end
      return safe_cleanup, layout
    end

    -- Force Overseer to prompt whenever a template defines params (e.g. VS Code tasks with inputs),
    -- even when defaults exist, pre-populating defaults in the form.
    local template = require("overseer.template")
    local orig_should_prompt = template._should_prompt
    template._should_prompt = function(disallow_prompt, param_schema, params)
      if disallow_prompt or vim.tbl_isempty(param_schema) then
        return orig_should_prompt(disallow_prompt, param_schema, params)
      end
      for k, schema in pairs(param_schema) do
        if params[k] == nil then
          if schema.default ~= nil then
            params[k] = vim.deepcopy(schema.default)
          end
          return true
        end
      end
      return orig_should_prompt(disallow_prompt, param_schema, params)
    end
  end,

  -- ----------------------------------------------------------------
  -- Keybindings
  -- ----------------------------------------------------------------
  keys = {

    -- ----------------------------------------------------------------
    -- Overrides for LazyVim's defaults because they are outdated
    -- ----------------------------------------------------------------
    -- Replace <leader>oi (old :OverseerInfo) with checkhealth
    {
      "<leader>oi",
      "<cmd>checkhealth overseer<cr>",
      desc = "Overseer health",
    },

    -- Disable <leader>oq, since :OverseerQuickAction no longer exists
    { "<leader>oq", false },

    -- ----------------------------------------------------------------
    -- Additional keybindings
    -- ----------------------------------------------------------------
    {
      "<leader>oo",
      "<cmd>OverseerRun<cr>",
      desc = "Run task",
    },
    {
      "<leader>ob",
      function()
        local overseer = require("overseer")
        local root = vim.fs.root(0, { "CMakePresets.json", "CMakeUserPresets.json", ".vscode", ".git" }) or vim.uv.cwd()
        local has_cmake_presets = vim.fn.filereadable(vim.fs.joinpath(root, "CMakePresets.json")) == 1
          or vim.fn.filereadable(vim.fs.joinpath(root, "CMakeUserPresets.json")) == 1

        if has_cmake_presets then
          local last_build = vim.g.overseer_last_cmake_preset or "default"
          vim.ui.input({
            prompt = "CMake Build (preset & optional target): ",
            default = last_build,
          }, function(input)
            if not input or input:match("^%s*$") then
              return
            end
            vim.g.overseer_last_cmake_preset = input

            local parts = vim.split(vim.trim(input), "%s+")
            local preset = parts[1] or "default"
            local target = nil
            local extra = {}

            local i = 2
            while i <= #parts do
              if parts[i] == "--target" and parts[i + 1] then
                target = parts[i + 1]
                i = i + 2
              elseif not target and not parts[i]:match("^%-") then
                target = parts[i]
                i = i + 1
              else
                table.insert(extra, parts[i])
                i = i + 1
              end
            end

            overseer.run_task({
              name = "CMake: Build Target / Custom...",
              params = {
                preset = preset,
                target = target or "",
                extra_args = table.concat(extra, " "),
              },
            }, function(_, err)
              if err then
                vim.notify("Overseer error: " .. tostring(err), vim.log.levels.ERROR)
              end
            end)
          end)
          return
        end

        local vscode_tasks = vim.fs.joinpath(root, ".vscode", "tasks.json")
        if vim.fn.filereadable(vscode_tasks) == 1 then
          require("overseer.template").list({ dir = root }, function(templates)
            local build_tasks = {}
            for _, t in ipairs(templates) do
              if t.tags and vim.tbl_contains(t.tags, "BUILD") then
                table.insert(build_tasks, t)
              end
            end

            if #build_tasks == 0 then
              overseer.run_task({})
              return
            end

            local choices = {}
            for _, t in ipairs(build_tasks) do
              table.insert(choices, t.name)
            end

            local default_choice = vim.g.overseer_last_vscode_build_task
            if not default_choice or not vim.tbl_contains(choices, default_choice) then
              for _, c in ipairs(choices) do
                if c:lower():match("%sbuild$") or c:lower():match("%[cmake/c%+%+%] build$") then
                  default_choice = c
                  break
                end
              end
              default_choice = default_choice or choices[1]
            end

            vim.ui.select(choices, {
              prompt = "Select Build Task:",
              default = default_choice,
            }, function(choice)
              if not choice then
                return
              end
              vim.g.overseer_last_vscode_build_task = choice
              overseer.run_task({ name = choice }, function(_, err)
                if err then
                  vim.notify("Overseer error: " .. tostring(err), vim.log.levels.ERROR)
                end
              end)
            end)
          end)
          return
        end

        vim.notify("No CMake presets or .vscode/tasks.json found in workspace", vim.log.levels.WARN)
      end,
      desc = "Build project / target",
    },
    {
      "<leader>or",
      function()
        local overseer = require("overseer")

        -- Get recently executed tasks, newest first
        local tasks = overseer.list_tasks({ recent_first = true })
        if vim.tbl_isempty(tasks) then
          vim.notify("No previous Overseer task to rerun", vim.log.levels.WARN)
          return
        end

        local task = tasks[1]

        -- In case task auto-disposal is configured, be defensive
        if task:is_disposed() then
          vim.notify("Last Overseer task was disposed", vim.log.levels.WARN)
          return
        end
        -- Optional: stop running tasks
        local force_stop = false
        task:restart(force_stop)
      end,
      desc = "Rerun last task",
    },
    {
      "<leader>os",
      function()
        local overseer = require("overseer")
        local tasks = overseer.list_tasks({ recent_first = true })
        if vim.tbl_isempty(tasks) then
          vim.notify("No Overseer task found", vim.log.levels.WARN)
          return
        end

        local task = tasks[1]
        if task:is_disposed() then
          vim.notify("Last Overseer task was disposed", vim.log.levels.WARN)
          return
        end

        local bufnr = task:get_bufnr()
        if not bufnr or bufnr == 0 then
          vim.notify("Last task has no output buffer", vim.log.levels.WARN)
          return
        end

        -- Check if a floating window is already displaying this buffer
        local float_win = nil
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_get_buf(win) == bufnr then
            local config = vim.api.nvim_win_get_config(win)
            if config.relative and config.relative ~= "" then
              float_win = win
              break
            end
          end
        end

        if float_win then
          pcall(vim.api.nvim_win_close, float_win, true)
        else
          task:open_output("float")
        end
      end,
      desc = "Toggle last task output float",
    },
  },
}
