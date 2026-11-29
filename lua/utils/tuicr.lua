---@meta
---@module "tuicr"
--- Integration for `tuicr` (TUI Code Review) in Neovim.
--- Provides floating terminal reviews for branches, commits, and worktree changes,
--- and exports review comments to machine-readable JSON (.review-comments.json) and Quickfix.
local M = {}

--- State tracker for the active floating review session
M.state = {
  win = nil,
  buf = nil,
  backdrop_win = nil,
  backdrop_buf = nil,
  git_root = nil,
}

--- Checks whether a TUICR review window is currently active and valid.
---@return boolean
function M.is_open()
  return M.state.win ~= nil and vim.api.nvim_win_is_valid(M.state.win)
end

--- Refocuses the active TUICR floating window and enters terminal insert mode.
---@return boolean success
function M.focus()
  if M.is_open() then
    vim.api.nvim_set_current_win(M.state.win)
    vim.cmd("startinsert")
    return true
  end
  return false
end

--- Closes the active TUICR floating window and its backdrop, if open.
function M.close()
  if M.state.backdrop_win and vim.api.nvim_win_is_valid(M.state.backdrop_win) then
    pcall(vim.api.nvim_win_close, M.state.backdrop_win, true)
  end
  if M.state.win and vim.api.nvim_win_is_valid(M.state.win) then
    pcall(vim.api.nvim_win_close, M.state.win, true)
  end
  M.state = {
    win = nil,
    buf = nil,
    backdrop_win = nil,
    backdrop_buf = nil,
    git_root = nil,
  }
end

--- Checks if the `tuicr` binary exists in PATH.
--- If not found, notifies the user with helpful installation instructions without throwing an error.
---@return boolean available True if tuicr is installed and executable, false otherwise.
function M.check_executable()
  if vim.fn.executable("tuicr") ~= 1 then
    vim.notify(
      "The 'tuicr' executable was not found in your PATH.\n\n"
        .. "Install tuicr using one of the following:\n"
        .. "  • Scoop (Windows): scoop install tuicr\n"
        .. "  • Cargo (Rust):    cargo install tuicr\n"
        .. "  • Install script:  curl -fsSL tuicr.dev/install.sh | sh\n"
        .. "  • Website:         https://tuicr.dev\n"
        .. "  • GitHub:          https://github.com/agavra/tuicr\n\n"
        .. "After installing, ensure 'tuicr' is in your system PATH.",
      vim.log.levels.WARN,
      { title = "TUICR Review" }
    )
    return false
  end
  return true
end

--- Determines the best matching tuicr theme based on Neovim's active colorscheme
--- or a user override in `vim.g.tuicr_theme`.
--- If `vim.g.tuicr_theme == "none"`, returns nil (no theme flag passed).
---@return string? theme
function M.get_theme()
  if vim.g.tuicr_theme and vim.g.tuicr_theme ~= "" then
    if vim.g.tuicr_theme == "none" then
      return nil
    end
    return vim.g.tuicr_theme
  end

  local cs = (vim.g.colors_name or ""):lower()
  local bg = vim.o.background or "dark"

  local map = {
    ["catppuccin-mocha"] = "catppuccin-mocha",
    ["catppuccin-macchiato"] = "catppuccin-macchiato",
    ["catppuccin-frappe"] = "catppuccin-frappe",
    ["catppuccin-latte"] = "catppuccin-latte",
    ["tokyonight-storm"] = "tokyo-night-storm",
    ["tokyonight-day"] = "tokyo-night-day",
    ["gruvbox-dark"] = "gruvbox-dark",
    ["gruvbox-light"] = "gruvbox-light",
    ["everforest-dark"] = "everforest-dark",
    ["everforest-light"] = "everforest-light",
    ["nord-dark"] = "nord-dark",
    ["nord-light"] = "nord-light",
    ["solarized-dark"] = "solarized-dark",
    ["solarized-light"] = "solarized-light",
    ["github-dark"] = "github-dark",
    ["github-light"] = "github-light",
    ["onedark"] = "onedark",
  }

  if map[cs] then
    return map[cs]
  end

  if cs:find("catppuccin") then
    if cs:find("latte") then
      return "catppuccin-latte"
    elseif cs:find("frappe") then
      return "catppuccin-frappe"
    elseif cs:find("macchiato") then
      return "catppuccin-macchiato"
    else
      return bg == "light" and "catppuccin-latte" or "catppuccin-mocha"
    end
  elseif cs:find("tokyonight") or cs:find("tokyo%-night") then
    return bg == "light" and "tokyo-night-day" or "tokyo-night-storm"
  elseif cs:find("gruvbox") then
    return bg == "light" and "gruvbox-light" or "gruvbox-dark"
  elseif cs:find("everforest") then
    return bg == "light" and "everforest-light" or "everforest-dark"
  elseif cs:find("nord") then
    return bg == "light" and "nord-light" or "nord-dark"
  elseif cs:find("solarized") then
    return bg == "light" and "solarized-light" or "solarized-dark"
  elseif cs:find("onedark") or cs:find("one%-dark") then
    return "onedark"
  elseif cs:find("github") then
    return bg == "light" and "github-light" or "github-dark"
  elseif cs:find("kanagawa") then
    return bg == "light" and "everforest-light" or "everforest-dark"
  end

  return bg == "light" and "light" or "dark"
end

--- Finds the Git repository root for the current buffer or working directory.
---@return string|nil root Absolute path to git root, or nil if not in a repository.
function M.get_git_root()
  local root = vim.fs.root(0, { ".git" }) or vim.fs.root((vim.uv or vim.loop).cwd(), { ".git" })
  if not root then
    vim.notify("Not in a git repository", vim.log.levels.WARN, { title = "TUICR Review" })
    return nil
  end
  return vim.fs.normalize(root)
end

--- Resolves a branch name or revision to a valid git reference.
--- Checks local ref first, then origin/<ref>.
---@param git_root string
---@param ref_name string
---@return string? resolved_ref
function M.resolve_ref(git_root, ref_name)
  ref_name = vim.trim(ref_name)
  if ref_name == "" then
    return nil
  end

  -- If it's already an explicit range with .. or ..., resolve both endpoints
  if ref_name:find("%.%.%.") then
    local a, b = ref_name:match("^(.-)%.%.%.(.*)$")
    local ra = M.resolve_ref(git_root, a) or a
    local rb = (b == "" or b == "HEAD") and "HEAD" or (M.resolve_ref(git_root, b) or b)
    return ra .. "..." .. rb
  elseif ref_name:find("%.%.") then
    local a, b = ref_name:match("^(.-)%.%.(.*)$")
    local ra = M.resolve_ref(git_root, a) or a
    local rb = (b == "" or b == "HEAD") and "HEAD" or (M.resolve_ref(git_root, b) or b)
    return ra .. ".." .. rb
  end

  -- 1. Check if exact ref is valid locally
  vim.fn.system({ "git", "-C", git_root, "rev-parse", "--verify", ref_name })
  if vim.v.shell_error == 0 then
    return ref_name
  end

  -- 2. Check if origin/<ref_name> is valid
  vim.fn.system({ "git", "-C", git_root, "rev-parse", "--verify", "origin/" .. ref_name })
  if vim.v.shell_error == 0 then
    return "origin/" .. ref_name
  end

  return nil
end

--- Discovers the likely default branch (e.g. main, master, develop, or origin/HEAD).
---@param git_root string
---@return string default_branch
function M.get_default_branch(git_root)
  -- 1. Try symbolic ref for origin/HEAD
  local ref = vim.fn.systemlist({ "git", "-C", git_root, "symbolic-ref", "--short", "refs/remotes/origin/HEAD" })[1]
  if vim.v.shell_error == 0 and ref and ref ~= "" then
    local branch = ref:gsub("^origin/", "")
    if branch ~= "" then
      return branch
    end
  end

  -- 2. Check candidate branches in common order of likelihood
  for _, candidate in ipairs({ "main", "master", "develop", "dev" }) do
    vim.fn.system({ "git", "-C", git_root, "rev-parse", "--verify", candidate })
    if vim.v.shell_error == 0 then
      return candidate
    end
    vim.fn.system({ "git", "-C", git_root, "rev-parse", "--verify", "origin/" .. candidate })
    if vim.v.shell_error == 0 then
      return candidate
    end
  end

  return "main"
end

--- Returns the name of the currently checked out branch.
---@param git_root string
---@return string
function M.get_current_branch(git_root)
  local branch = vim.fn.systemlist({ "git", "-C", git_root, "branch", "--show-current" })[1]
  return branch or ""
end

--- Returns a list of git branches (local and remote) for completion.
---@param git_root string
---@return string[]
function M.get_branches(git_root)
  local branches = {}
  local out = vim.fn.systemlist({ "git", "-C", git_root, "branch", "-a", "--format=%(refname:short)" })
  if vim.v.shell_error == 0 then
    for _, b in ipairs(out) do
      b = vim.trim(b)
      if b ~= "" and not b:find("^origin/HEAD") and not b:find("%*") then
        table.insert(branches, b)
      end
    end
  end
  return branches
end

--- Queries tuicr for saved review comments, writes them to .review-comments.json,
--- and populates Neovim's Quickfix list.
---@param git_root string
function M.export_comments(git_root)
  git_root = git_root or M.get_git_root()
  if not git_root then
    return
  end

  if vim.fn.executable("tuicr") ~= 1 then
    return
  end

  -- Query tuicr review comments
  local out = vim.fn.system({ "tuicr", "review", "comments" })
  if vim.v.shell_error ~= 0 or not out or out:match("^%s*$") then
    return
  end

  local ok, comments = pcall(vim.json.decode, out)
  if not ok or type(comments) ~= "table" or #comments == 0 then
    return
  end

  -- 1. Save machine-readable JSON to root of git repository
  local json_file = vim.fs.normalize(git_root .. "/.review-comments.json")
  local f = io.open(json_file, "w")
  if f then
    f:write(out)
    f:close()
  end

  -- 2. Populate Neovim Quickfix list
  local qf_items = {}
  for _, c in ipairs(comments) do
    local rel_file = c.file or c.path or ""
    local line_num = c.start_line or c.line or 1
    local ctype = c.comment_type or c.type or "note"
    local content = (c.content or ""):gsub("\r?\n", " ")
    table.insert(qf_items, {
      filename = vim.fs.normalize(git_root .. "/" .. rel_file),
      lnum = line_num,
      text = string.format("[%s] %s", ctype:upper(), content),
      type = (ctype == "issue" or ctype == "error") and "E" or "W",
    })
  end

  if #qf_items > 0 then
    vim.fn.setqflist(qf_items, "r")
    vim.fn.setqflist({}, "a", { title = "TUICR Review (" .. #comments .. " comments)" })
  end

  vim.notify(
    string.format(
      "Review comments exported:\n  • %d comment(s) saved to .review-comments.json\n  • Loaded into Quickfix list (<leader>jo to view)",
      #comments
    ),
    vim.log.levels.INFO,
    { title = "TUICR Review" }
  )
end

--- Opens tuicr in a centered floating window with modal backdrop protection.
---@param args string|string[] The arguments to pass to tuicr (e.g. "-r main..HEAD" or "-w")
---@param git_root string The repository root directory to run in.
function M.open(args, git_root)
  if not M.check_executable() then
    return
  end

  -- If already open, bring to front and focus
  if M.is_open() then
    M.focus()
    vim.notify("Refocused active TUICR session. Press 'q' inside tuicr or run :TuicrClose to exit.", vim.log.levels.INFO, { title = "TUICR Review" })
    return
  end

  git_root = git_root or M.get_git_root()
  if not git_root then
    return
  end

  -- 1. Create a full-screen semi-transparent backdrop (zindex 40)
  -- This prevents background windows from capturing stray mouse clicks or focus leaks
  local backdrop_buf = vim.api.nvim_create_buf(false, true)
  local backdrop_win = vim.api.nvim_open_win(backdrop_buf, false, {
    relative = "editor",
    width = vim.o.columns,
    height = vim.o.lines,
    row = 0,
    col = 0,
    style = "minimal",
    focusable = true,
    zindex = 40,
  })
  vim.bo[backdrop_buf].buftype = "nofile"
  vim.bo[backdrop_buf].bufhidden = "wipe"
  pcall(function()
    vim.wo[backdrop_win].winblend = 40
  end)

  -- 2. Create the centered TUICR float (zindex 50)
  local width = math.floor(vim.o.columns * 0.92)
  local height = math.floor(vim.o.lines * 0.90)
  local col = math.floor((vim.o.columns - width) / 2)
  local row = math.floor((vim.o.lines - height) / 2)

  local buf = vim.api.nvim_create_buf(false, true)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    col = col,
    row = row,
    style = "minimal",
    border = "rounded",
    title = " TUICR Code Review ",
    title_pos = "center",
    zindex = 50,
  })

  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"

  -- Store state
  M.state = {
    win = win,
    buf = buf,
    backdrop_win = backdrop_win,
    backdrop_buf = backdrop_buf,
    git_root = git_root,
  }

  -- If the backdrop receives focus (e.g. user clicks outside the float),
  -- immediately bounce focus back to the TUICR window
  vim.api.nvim_create_autocmd("WinEnter", {
    buffer = backdrop_buf,
    callback = function()
      if M.is_open() then
        M.focus()
      end
    end,
  })

  -- Whenever TUICR buffer or window is entered, ensure terminal insert mode is active
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    buffer = buf,
    callback = function()
      vim.cmd("startinsert")
    end,
  })

  -- Override global terminal-mode keys (<C-h>, <C-j>, <C-k>, <C-l>, <C-x>) buffer-locally
  -- so that navigation and keys pass straight to tuicr without jumping to background splits!
  for _, key in ipairs({ "<C-h>", "<C-j>", "<C-k>", "<C-l>", "<C-x>" }) do
    vim.keymap.set("t", key, key, { buffer = buf, nowait = true })
  end

  -- If user ever ends up in normal mode inside the float, pressing i, <CR>, <Space>,
  -- <C-d>, or <C-u> automatically returns to terminal insert mode
  for _, key in ipairs({ "i", "a", "<CR>", "<Space>", "<C-d>", "<C-u>" }) do
    vim.keymap.set("n", key, "<cmd>startinsert<cr>", { buffer = buf, nowait = true })
  end
  vim.keymap.set("n", "q", function()
    M.close()
  end, { buffer = buf, nowait = true, desc = "Close TUICR" })

  -- Handle window resize
  local resize_au = vim.api.nvim_create_autocmd("VimResized", {
    callback = function()
      if not M.is_open() then
        return
      end
      if backdrop_win and vim.api.nvim_win_is_valid(backdrop_win) then
        vim.api.nvim_win_set_config(backdrop_win, {
          width = vim.o.columns,
          height = vim.o.lines,
        })
      end
      if win and vim.api.nvim_win_is_valid(win) then
        local new_w = math.floor(vim.o.columns * 0.92)
        local new_h = math.floor(vim.o.lines * 0.90)
        vim.api.nvim_win_set_config(win, {
          width = new_w,
          height = new_h,
          col = math.floor((vim.o.columns - new_w) / 2),
          row = math.floor((vim.o.lines - new_h) / 2),
        })
      end
    end,
  })

  -- Construct terminal command with matching theme
  local cmd_parts = { "tuicr" }

  local theme = M.get_theme()
  local has_theme = false
  if type(args) == "string" and args:find("%-%-theme") then
    has_theme = true
  end

  if not has_theme and theme and theme ~= "" and theme ~= "none" then
    table.insert(cmd_parts, "--theme " .. theme)
  end

  if type(args) == "string" and args ~= "" then
    table.insert(cmd_parts, args)
  elseif type(args) == "table" and #args > 0 then
    table.insert(cmd_parts, table.concat(args, " "))
  end

  local cmd = table.concat(cmd_parts, " ")

  vim.fn.termopen(cmd, {
    cwd = git_root,
    on_exit = function(_, exit_code)
      pcall(vim.api.nvim_del_autocmd, resize_au)

      -- Capture output from buffer in case tuicr failed or printed an error
      local buf_lines = vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or {}
      local error_output = {}
      for _, l in ipairs(buf_lines) do
        local t = vim.trim(l)
        if t ~= "" and not t:find("%[Process exited") then
          table.insert(error_output, t)
        end
      end

      -- Close both windows
      M.close()

      if exit_code ~= 0 then
        local err_text = table.concat(error_output, "\n")
        if err_text ~= "" then
          vim.notify(
            string.format("TUICR failed (exit code %d):\n%s", exit_code, err_text),
            vim.log.levels.ERROR,
            { title = "TUICR Review" }
          )
        else
          vim.notify(
            string.format("TUICR process exited with code %d", exit_code),
            vim.log.levels.WARN,
            { title = "TUICR Review" }
          )
        end
        return
      end

      -- Automatically export review comments on successful exit
      pcall(M.export_comments, git_root)
    end,
  })

  vim.cmd("startinsert")
end

--- Starts a review comparing current branch against a base branch / revision.
--- If target_branch is omitted, prompts the user with the detected default branch prefilled.
---@param target_branch? string Optional target branch or revision to compare against.
function M.review_branch(target_branch)
  if not M.check_executable() then
    return
  end

  -- If already open, refocus
  if M.is_open() then
    M.focus()
    vim.notify("Refocused active TUICR review window.", vim.log.levels.INFO, { title = "TUICR Review" })
    return
  end

  local git_root = M.get_git_root()
  if not git_root then
    return
  end

  local function start_review(input)
    if not input or input:match("^%s*$") then
      return
    end
    input = vim.trim(input)

    local target_ref = M.resolve_ref(git_root, input)
    if not target_ref then
      vim.notify(
        string.format("Target branch or revision '%s' was not found (checked locally and on 'origin/').", input),
        vim.log.levels.ERROR,
        { title = "TUICR Review" }
      )
      return
    end

    -- Construct PR-style merge base range if user didn't specify explicit range dots
    local rev_range
    if target_ref:find("%.%.") then
      rev_range = target_ref
    else
      rev_range = target_ref .. "...HEAD"
    end

    -- Check if there are changes between target and HEAD before launching
    local diff_files = vim.fn.systemlist({ "git", "-C", git_root, "diff", "--name-only", rev_range })
    if vim.v.shell_error == 0 and #diff_files == 0 then
      local status_files = vim.fn.systemlist({ "git", "-C", git_root, "status", "--porcelain" })
      if #status_files == 0 then
        vim.notify(
          string.format("No changes found between '%s' and HEAD to review.", target_ref),
          vim.log.levels.INFO,
          { title = "TUICR Review" }
        )
        return
      end
    end

    M.open("-r " .. rev_range, git_root)
  end

  if target_branch and target_branch ~= "" then
    start_review(target_branch)
    return
  end

  local default_branch = M.get_default_branch(git_root)
  local current_branch = M.get_current_branch(git_root)

  local prompt_default = default_branch
  if current_branch == default_branch then
    prompt_default = "origin/" .. default_branch
  end

  vim.ui.input({
    prompt = "Review branch against (target branch/revision): ",
    default = prompt_default,
  }, function(input)
    start_review(input)
  end)
end

--- Starts a review of uncommitted working-tree changes (`tuicr -w`).
function M.review_worktree()
  if not M.check_executable() then
    return
  end

  if M.is_open() then
    M.focus()
    vim.notify("Refocused active TUICR review window.", vim.log.levels.INFO, { title = "TUICR Review" })
    return
  end

  local git_root = M.get_git_root()
  if not git_root then
    return
  end

  M.open("-w", git_root)
end

--- Starts an interactive review session (or passes arbitrary CLI args).
---@param args? string
function M.review_interactive(args)
  if not M.check_executable() then
    return
  end

  if M.is_open() then
    M.focus()
    vim.notify("Refocused active TUICR review window.", vim.log.levels.INFO, { title = "TUICR Review" })
    return
  end

  local git_root = M.get_git_root()
  if not git_root then
    return
  end

  M.open(args or "", git_root)
end

--- Registers user commands and command completions.
function M.setup()
  -- :Tuicr [args]
  vim.api.nvim_create_user_command("Tuicr", function(opts)
    if opts.args == "" then
      M.review_interactive()
    else
      M.review_interactive(opts.args)
    end
  end, {
    nargs = "*",
    desc = "Open TUICR Code Review",
    complete = function(arg_lead)
      local git_root = M.get_git_root()
      if not git_root then
        return {}
      end
      local branches = M.get_branches(git_root)
      local matches = {}
      for _, b in ipairs(branches) do
        if b:find(arg_lead, 1, true) then
          table.insert(matches, b)
        end
      end
      return matches
    end,
  })

  -- :TuicrReview [target_branch]
  vim.api.nvim_create_user_command("TuicrReview", function(opts)
    M.review_branch(opts.args ~= "" and opts.args or nil)
  end, {
    nargs = "?",
    desc = "Review current branch against target branch in TUICR",
    complete = function(arg_lead)
      local git_root = M.get_git_root()
      if not git_root then
        return {}
      end
      local branches = M.get_branches(git_root)
      local matches = {}
      for _, b in ipairs(branches) do
        if b:find(arg_lead, 1, true) then
          table.insert(matches, b)
        end
      end
      return matches
    end,
  })

  -- :TuicrWorktree
  vim.api.nvim_create_user_command("TuicrWorktree", function()
    M.review_worktree()
  end, {
    desc = "Review uncommitted working tree changes in TUICR",
  })

  -- :TuicrExport
  vim.api.nvim_create_user_command("TuicrExport", function()
    M.export_comments()
  end, {
    desc = "Export TUICR review comments to .review-comments.json and Quickfix",
  })

  -- :TuicrFocus
  vim.api.nvim_create_user_command("TuicrFocus", function()
    if not M.focus() then
      vim.notify("No active TUICR window to focus.", vim.log.levels.WARN, { title = "TUICR Review" })
    end
  end, {
    desc = "Focus active TUICR floating window",
  })

  -- :TuicrClose
  vim.api.nvim_create_user_command("TuicrClose", function()
    if M.is_open() then
      M.close()
      vim.notify("Closed TUICR window.", vim.log.levels.INFO, { title = "TUICR Review" })
    else
      vim.notify("No active TUICR window to close.", vim.log.levels.INFO, { title = "TUICR Review" })
    end
  end, {
    desc = "Close active TUICR floating window",
  })
end

return M
