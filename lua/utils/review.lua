---@meta
---@module "review"
--- Dual-view Diffview code review workflow (Phase 1).
--- Manages paired Diffview tabs for full-range diffs (`DiffviewOpen`) and
--- per-commit history (`DiffviewFileHistory`), with a range picker and fast toggling.
local git_helpers = require("utils.git_helpers")

local M = {}

local NOTIFY_TITLE = "Code Review"

M.COMMENT_TYPES = { "note", "issue", "question", "nit" }
M.NAMESPACE = vim.api.nvim_create_namespace("review_notes")

local TYPE_STYLE = {
  note = { sign = "N", hl = "ReviewNoteInfo" },
  issue = { sign = "!", hl = "ReviewNoteIssue" },
  error = { sign = "!", hl = "ReviewNoteIssue" },
  question = { sign = "?", hl = "ReviewNoteQuestion" },
  nit = { sign = "~", hl = "ReviewNoteNit" },
}

---@class ReviewSessionState
---@field git_root string|nil
---@field diff_range string|nil
---@field history_range string|nil
---@field diff_tab integer|nil
---@field history_tab integer|nil
M.state = {
  git_root = nil,
  diff_range = nil,
  history_range = nil,
  diff_tab = nil,
  history_tab = nil,
}

--- Checks whether a tabpage handle is non-nil and still valid.
---@param tab integer|nil
---@return boolean
function M.is_tab_valid(tab)
  return tab ~= nil and vim.api.nvim_tabpage_is_valid(tab)
end

--- Checks whether at least one review tab is currently open.
---@return boolean
function M.is_active()
  return M.is_tab_valid(M.state.diff_tab) or M.is_tab_valid(M.state.history_tab)
end

--- Computes paired `DiffviewOpen` and `DiffviewFileHistory` range arguments
--- from a target ref, explicit range (`..` / `...`), or `"WORKTREE"`.
---@param target_ref string
---@return { diff_range: string, history_range: string|nil }
function M.build_ranges(target_ref)
  local trimmed = vim.trim(target_ref or "")
  if trimmed:upper() == "WORKTREE" then
    return { diff_range = "WORKTREE", history_range = nil }
  end

  local wt_base = trimmed:match("^WT:(.+)$")
  if wt_base then
    wt_base = vim.trim(wt_base)
    return {
      diff_range = wt_base,
      history_range = wt_base .. "..HEAD",
    }
  end

  if trimmed:find("%.%.%.") then
    local a, b = trimmed:match("^(.-)%.%.%.(.*)$")
    b = (b == "" or b == nil) and "HEAD" or b
    return {
      diff_range = a .. "..." .. b,
      history_range = a .. ".." .. b,
    }
  elseif trimmed:find("%.%.") then
    return {
      diff_range = trimmed,
      history_range = trimmed,
    }
  end

  return {
    diff_range = trimmed .. "...HEAD",
    history_range = trimmed .. "..HEAD",
  }
end

--- Orients a single target ref based on ahead/behind commit counts relative to HEAD.
--- If HEAD has no commits ahead of `target_ref` (`ahead == 0`) while `target_ref` has
--- incoming commits (`behind > 0`), orients as `HEAD...<target_ref>` so incoming changes
--- are shown instead of an empty diff.
---@param git_root string
---@param target_ref string
---@return { diff_range: string, history_range: string|nil, incoming: boolean }
function M.orient_range(git_root, target_ref)
  local trimmed = vim.trim(target_ref or "")
  if trimmed:upper() == "WORKTREE" or trimmed:match("^WT:") or trimmed:find("%.%.") then
    local ranges = M.build_ranges(trimmed)
    return {
      diff_range = ranges.diff_range,
      history_range = ranges.history_range,
      incoming = false,
    }
  end

  local counts = vim.fn.systemlist({
    "git",
    "-C",
    git_root,
    "rev-list",
    "--left-right",
    "--count",
    trimmed .. "...HEAD",
  })[1]

  if vim.v.shell_error == 0 and counts then
    local behind_str, ahead_str = counts:match("^(%d+)%s+(%d+)$")
    local behind = tonumber(behind_str) or 0
    local ahead = tonumber(ahead_str) or 0
    if ahead == 0 and behind > 0 then
      return {
        diff_range = "HEAD..." .. trimmed,
        history_range = "HEAD.." .. trimmed,
        incoming = true,
      }
    end
  end

  local ranges = M.build_ranges(trimmed)
  return {
    diff_range = ranges.diff_range,
    history_range = ranges.history_range,
    incoming = false,
  }
end

--- Builds candidate range items for the range picker.
---@param git_root string
---@return table[] items
function M.build_range_candidates(git_root)
  local default_branch = git_helpers.get_default_branch(git_root)
  local current_branch = git_helpers.get_current_branch(git_root)

  local default_target = default_branch
  if current_branch == default_branch then
    local origin_default = "origin/" .. default_branch
    if git_helpers.resolve_ref(git_root, origin_default) then
      default_target = origin_default
    end
  end

  local items = {
    {
      text = string.format("Branch + Uncommitted vs %s (%s -> Working Tree)", default_target, default_target),
      range = "WT:" .. default_target,
    },
    {
      text = string.format("Branch vs %s (%s...HEAD)", default_target, default_target),
      range = default_target,
    },
    {
      text = "Worktree / Uncommitted changes (HEAD -> Working Tree)",
      range = "WORKTREE",
    },
    {
      text = "Last commit (HEAD~1..HEAD)",
      range = "HEAD~1..HEAD",
    },
    {
      text = "Last 5 commits (HEAD~5..HEAD)",
      range = "HEAD~5..HEAD",
    },
    {
      text = "Custom ref or range...",
      range = "CUSTOM",
    },
  }

  local seen = {
    [default_target] = true,
    [current_branch] = true,
  }

  for _, branch in ipairs(git_helpers.get_branches(git_root)) do
    if not seen[branch] then
      seen[branch] = true
      table.insert(items, {
        text = string.format("Branch: %s (%s...HEAD)", branch, branch),
        range = branch,
      })
    end
  end

  return items
end

--- Closes a single Diffview tabpage safely.
---@param tab integer|nil
local function close_diffview_tab(tab)
  if not M.is_tab_valid(tab) then
    return
  end
  pcall(vim.api.nvim_set_current_tabpage, tab)
  pcall(vim.cmd, "DiffviewClose")
  if M.is_tab_valid(tab) and #vim.api.nvim_list_tabpages() > 1 then
    pcall(vim.cmd, "tabclose")
  end
end

--- Closes the active dual-tab review session, if any.
---@param silent? boolean Suppress user notification.
function M.close(silent)
  local had_session = M.is_active()
  close_diffview_tab(M.state.history_tab)
  close_diffview_tab(M.state.diff_tab)

  M.state = {
    git_root = nil,
    diff_range = nil,
    history_range = nil,
    diff_tab = nil,
    history_tab = nil,
  }

  if had_session and not silent then
    vim.notify("Closed review session.", vim.log.levels.INFO, { title = NOTIFY_TITLE })
  end
end

--- Opens paired Diffview tabs (full range diff + commit history) for a resolved range.
---@param git_root string
---@param diff_range string
---@param history_range string|nil
function M.open_session(git_root, diff_range, history_range)
  M.close(true)

  local repo_flag = "-C" .. vim.fn.fnameescape(git_root)

  -- 1. Open full range diff (or worktree diff)
  if diff_range == "WORKTREE" then
    vim.cmd("DiffviewOpen " .. repo_flag)
  else
    vim.cmd("DiffviewOpen " .. repo_flag .. " " .. vim.fn.fnameescape(diff_range))
  end
  local diff_tab = vim.api.nvim_get_current_tabpage()

  -- 2. Open per-commit history for the same range
  if history_range and history_range ~= "" then
    vim.cmd("DiffviewFileHistory " .. repo_flag .. " --range=" .. vim.fn.fnameescape(history_range))
  else
    vim.cmd("DiffviewFileHistory " .. repo_flag)
  end
  local history_tab = vim.api.nvim_get_current_tabpage()

  -- 3. Focus the full range diff tab first
  if M.is_tab_valid(diff_tab) then
    vim.api.nvim_set_current_tabpage(diff_tab)
  end

  M.state = {
    git_root = git_root,
    diff_range = diff_range,
    history_range = history_range,
    diff_tab = diff_tab,
    history_tab = history_tab,
  }
end

--- Resolves a user-supplied ref/range string and launches the review session.
---@param git_root string
---@param raw_input string
local function launch_from_input(git_root, raw_input)
  local trimmed = vim.trim(raw_input or "")
  if trimmed == "" then
    return
  end

  if trimmed:upper() == "WORKTREE" then
    local ranges = M.build_ranges("WORKTREE")
    M.open_session(git_root, ranges.diff_range, ranges.history_range)
    return
  end

  local wt_base = trimmed:match("^WT:(.+)$")
  if wt_base then
    local resolved = git_helpers.resolve_ref(git_root, wt_base)
    if not resolved then
      vim.notify(
        string.format("Ref '%s' was not found (checked locally and on 'origin/').", wt_base),
        vim.log.levels.ERROR,
        { title = NOTIFY_TITLE }
      )
      return
    end
    local ranges = M.build_ranges("WT:" .. resolved)
    M.open_session(git_root, ranges.diff_range, ranges.history_range)
    return
  end

  local resolved = git_helpers.resolve_ref(git_root, trimmed)
  if not resolved then
    vim.notify(
      string.format("Ref or range '%s' was not found (checked locally and on 'origin/').", trimmed),
      vim.log.levels.ERROR,
      { title = NOTIFY_TITLE }
    )
    return
  end

  local ranges = M.orient_range(git_root, resolved)
  if ranges.incoming then
    vim.notify(
      string.format("Reviewing incoming changes from '%s' (%s).", resolved, ranges.diff_range),
      vim.log.levels.INFO,
      { title = NOTIFY_TITLE }
    )
  end
  M.open_session(git_root, ranges.diff_range, ranges.history_range)
end

--- Opens a picker to choose the review range, then invokes `on_select(range)`.
---@param git_root string
---@param on_select fun(range: string)
function M.pick_range(git_root, on_select)
  local items = M.build_range_candidates(git_root)

  local function handle_choice(choice)
    if not choice then
      return
    end
    if choice == "CUSTOM" then
      vim.ui.input({
        prompt = "Review ref or range (e.g. main, HEAD~3..HEAD, WT:main): ",
        default = git_helpers.get_default_branch(git_root),
      }, function(input)
        if input and vim.trim(input) ~= "" then
          on_select(vim.trim(input))
        end
      end)
      return
    end
    on_select(choice)
  end

  local ok, snacks = pcall(require, "snacks")
  if ok and snacks.picker then
    snacks.picker({
      prompt = "Review Range: ",
      items = items,
      format = function(item)
        return { { item.text } }
      end,
      confirm = function(picker, item)
        picker:close()
        if item and item.range then
          handle_choice(item.range)
        end
      end,
    })
    return
  end

  vim.ui.select(items, {
    prompt = "Review Range:",
    format_item = function(item)
      return item.text
    end,
  }, function(item)
    if item and item.range then
      handle_choice(item.range)
    end
  end)
end

--- Starts a dual-tab Diffview review session.
--- If `range_input` is omitted, opens the interactive range picker.
---@param range_input? string
function M.start(range_input)
  local git_root = git_helpers.get_git_root(NOTIFY_TITLE)
  if not git_root then
    return
  end

  if range_input and vim.trim(range_input) ~= "" then
    launch_from_input(git_root, range_input)
    return
  end

  M.pick_range(git_root, function(selected)
    launch_from_input(git_root, selected)
  end)
end

--- Attempts to focus `rel_path` in the currently active Diffview tab, if supported.
---@param rel_path string|nil
local function sync_diffview_file(rel_path)
  if not rel_path or rel_path == "" then
    return
  end
  local ok, lib = pcall(require, "diffview.lib")
  if not ok or not lib or type(lib.get_current_view) ~= "function" then
    return
  end
  local view = lib.get_current_view()
  if not view then
    return
  end
  if type(view.set_file_by_path) == "function" then
    pcall(view.set_file_by_path, view, rel_path)
  end
end

--- Toggles between the full range diff tab and the per-commit history tab,
--- syncing the currently focused file when possible.
function M.toggle_view()
  local cur_tab = vim.api.nvim_get_current_tabpage()
  local diff_valid = M.is_tab_valid(M.state.diff_tab)
  local history_valid = M.is_tab_valid(M.state.history_tab)

  if not diff_valid and not history_valid then
    vim.notify("No active review session. Run :ReviewStart to begin.", vim.log.levels.INFO, { title = NOTIFY_TITLE })
    return
  end

  local loc = M.resolve_location(0, 1, 1)
  local target_tab = nil

  if cur_tab == M.state.diff_tab and history_valid then
    target_tab = M.state.history_tab
  elseif cur_tab == M.state.history_tab and diff_valid then
    target_tab = M.state.diff_tab
  elseif diff_valid then
    target_tab = M.state.diff_tab
  elseif history_valid then
    target_tab = M.state.history_tab
  end

  if target_tab then
    vim.api.nvim_set_current_tabpage(target_tab)
    if loc then
      sync_diffview_file(loc.file)
    end
  end
end

--- Registers user commands for the review workflow.
function M.setup()
  vim.api.nvim_create_user_command("ReviewStart", function(opts)
    M.start(opts.args ~= "" and opts.args or nil)
  end, {
    nargs = "?",
    desc = "Start dual-tab Diffview code review",
    complete = function(arg_lead)
      local git_root = git_helpers.get_git_root(NOTIFY_TITLE)
      if not git_root then
        return {}
      end
      local candidates = { "WORKTREE" }
      vim.list_extend(candidates, git_helpers.get_branches(git_root))
      local matches = {}
      for _, item in ipairs(candidates) do
        if item:find(arg_lead, 1, true) then
          table.insert(matches, item)
        end
      end
      return matches
    end,
  })

  vim.api.nvim_create_user_command("ReviewToggle", function()
    M.toggle_view()
  end, {
    desc = "Toggle between full range diff and commit history tabs",
  })

  vim.api.nvim_create_user_command("ReviewClose", function()
    M.close(false)
  end, {
    desc = "Close active Diffview code review session",
  })

  vim.api.nvim_create_user_command("ReviewNote", function(opts)
    local l1 = opts.range > 0 and opts.line1 or nil
    local l2 = opts.range > 0 and opts.line2 or nil
    M.add_or_edit_note(l1, l2)
  end, {
    range = true,
    desc = "Add or edit a review note at the current line/selection",
  })

  vim.api.nvim_create_user_command("ReviewNoteDelete", function()
    M.delete_note_at_cursor()
  end, {
    desc = "Delete the review note at the current line",
  })

  vim.api.nvim_create_user_command("ReviewRefresh", function()
    M.refresh_all_buffers()
  end, {
    desc = "Refresh inline review note annotations across open buffers",
  })

  vim.api.nvim_create_user_command("ReviewList", function()
    M.list_notes()
  end, {
    desc = "Browse all review notes in the current repository",
  })

  vim.api.nvim_create_user_command("ReviewQuickfix", function()
    M.to_quickfix()
  end, {
    desc = "Load review notes into the Quickfix list",
  })

  vim.api.nvim_create_user_command("ReviewExportMd", function()
    M.export_markdown()
  end, {
    desc = "Copy all review notes as formatted Markdown to the clipboard",
  })

  vim.api.nvim_create_user_command("ReviewClear", function()
    M.clear_notes(false)
  end, {
    desc = "Clear all review notes in .review-comments.json",
  })

  M.setup_highlights()

  local group = vim.api.nvim_create_augroup("ReviewNotesRender", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWinEnter" }, {
    group = group,
    callback = function(args)
      pcall(M.render_buffer, args.buf)
    end,
  })
end

-- ---------------------------------------------------------------------------
--  Phase 2: File & Line-Tagged Review Notes (.review-comments.json)
-- ---------------------------------------------------------------------------

--- Resolves `(git_root, rel_path, start_line, end_line, side, commit)` from a buffer
--- (supports both regular file buffers and `diffview://` virtual buffers).
---@param bufnr? integer Buffer handle (defaults to 0 / current buffer).
---@param start_line? integer Optional 1-based start line.
---@param end_line? integer Optional 1-based end line.
---@return { git_root: string, file: string, start_line: integer, end_line: integer, side: string, commit: string|nil }|nil
function M.resolve_location(bufnr, start_line, end_line)
  bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if not buf_name or buf_name == "" then
    return nil
  end

  local norm_name = buf_name:gsub("\\", "/")
  local git_root = nil
  local rel_path = nil
  local side = "new"
  local commit = nil

  if norm_name:match("^diffview://") then
    local stripped = norm_name:gsub("^diffview://+", "")
    -- Windows paths in diffview:// may look like diffview:///C:/repo/.git/<rev>/<file>
    local repo_part, rev_part, file_part = stripped:match("^(.-)/%.git/([^/]+)/(.+)$")
    if not repo_part or not file_part or file_part == "" then
      return nil
    end
    git_root = vim.fs.normalize(repo_part)
    rel_path = file_part
    side = "old"
    if rev_part and not rev_part:match("^:%d+:$") then
      commit = rev_part
    end
  else
    -- Skip non-file special buffers (e.g. DiffviewFiles panel, quickfix, terminal)
    local bt = vim.bo[bufnr].buftype
    if bt ~= "" then
      return nil
    end
    local norm_file = vim.fs.normalize(buf_name)
    git_root = vim.fs.root(norm_file, { ".git" })
      or M.state.git_root
      or git_helpers.get_git_root(NOTIFY_TITLE, { silent = true })
    if not git_root then
      return nil
    end
    git_root = vim.fs.normalize(git_root)
    local prefix = git_root:gsub("/$", "") .. "/"
    if norm_file:sub(1, #prefix) == prefix then
      rel_path = norm_file:sub(#prefix + 1)
    else
      rel_path = vim.fn.fnamemodify(norm_file, ":.")
    end
  end

  local cur_line = vim.api.nvim_win_get_cursor(0)[1]
  local l1 = start_line or cur_line
  local l2 = end_line or l1
  if l1 > l2 then
    l1, l2 = l2, l1
  end

  return {
    git_root = git_root,
    file = rel_path:gsub("\\", "/"),
    start_line = math.max(1, l1),
    end_line = math.max(1, l2),
    side = side,
    commit = commit,
  }
end

--- Returns the path to `.review-comments.json` for a repository.
---@param git_root string
---@return string
function M.comments_file(git_root)
  return vim.fs.normalize(git_root .. "/.review-comments.json")
end

--- Loads all review comments from `<git_root>/.review-comments.json`.
---@param git_root string
---@return table[]
function M.load_comments(git_root)
  local path = M.comments_file(git_root)
  local f = io.open(path, "r")
  if not f then
    return {}
  end
  local raw = f:read("*a")
  f:close()
  if not raw or raw:match("^%s*$") then
    return {}
  end
  local ok, decoded = pcall(vim.json.decode, raw)
  if not ok or type(decoded) ~= "table" then
    return {}
  end
  return decoded
end

--- Writes review comments to `<git_root>/.review-comments.json`.
---@param git_root string
---@param comments table[]
---@return boolean ok
function M.save_comments(git_root, comments)
  local path = M.comments_file(git_root)
  local encoded = vim.json.encode(comments or {})
  local f, err = io.open(path, "w")
  if not f then
    vim.notify("Failed to write " .. path .. ": " .. tostring(err), vim.log.levels.ERROR, { title = NOTIFY_TITLE })
    return false
  end
  f:write(encoded .. "\n")
  f:close()
  return true
end

--- Finds the first comment in `comments` matching `rel_path` whose line span covers `line`.
---@param comments table[]
---@param rel_path string
---@param line integer
---@return integer|nil index
---@return table|nil comment
function M.find_comment_at(comments, rel_path, line)
  local norm = rel_path:gsub("\\", "/")
  for idx, c in ipairs(comments) do
    local c_file = (c.file or c.path or ""):gsub("\\", "/")
    local s_line = c.start_line or c.line or 0
    local e_line = c.end_line or s_line
    if c_file == norm and line >= s_line and line <= e_line then
      return idx, c
    end
  end
  return nil, nil
end

--- Inserts or updates a review comment and persists `.review-comments.json`.
---@param git_root string
---@param entry table
---@return table[] comments
---@return table saved_entry
function M.upsert_comment(git_root, entry)
  local comments = M.load_comments(git_root)
  local target_idx = nil

  if entry.id then
    for idx, c in ipairs(comments) do
      if c.id == entry.id then
        target_idx = idx
        break
      end
    end
  end

  local saved = vim.tbl_extend("force", {}, entry)
  if not saved.id or saved.id == "" then
    saved.id = string.format("rv-%d-%d", os.time(), math.random(1000, 9999))
  end

  if target_idx then
    comments[target_idx] = saved
  else
    table.insert(comments, saved)
  end

  M.save_comments(git_root, comments)
  return comments, saved
end

--- Deletes the review comment covering `rel_path:line` and persists `.review-comments.json`.
---@param git_root string
---@param rel_path string
---@param line integer
---@return table|nil deleted
---@return table[] remaining
function M.delete_comment_at(git_root, rel_path, line)
  local comments = M.load_comments(git_root)
  local idx, existing = M.find_comment_at(comments, rel_path, line)
  if not idx then
    return nil, comments
  end
  table.remove(comments, idx)
  M.save_comments(git_root, comments)
  return existing, comments
end

--- Opens a floating note editor for creating or editing a review comment.
---@param loc { git_root: string, file: string, start_line: integer, end_line: integer, side: string, commit: string|nil }
---@param existing table|nil
---@param on_save fun(content: string, comment_type: string)
function M.open_note_editor(loc, existing, on_save)
  local type_idx = 1
  local initial_type = existing and (existing.comment_type or existing.type) or "note"
  for i, t in ipairs(M.COMMENT_TYPES) do
    if t == initial_type then
      type_idx = i
      break
    end
  end

  local line_label = loc.start_line == loc.end_line and tostring(loc.start_line)
    or string.format("%d-%d", loc.start_line, loc.end_line)

  local function make_title()
    return string.format(" Review Note: %s:%s [%s] ", loc.file, line_label, M.COMMENT_TYPES[type_idx]:upper())
  end

  local width = math.min(72, math.max(48, math.floor(vim.o.columns * 0.5)))
  local height = 6
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"

  if existing and existing.content and existing.content ~= "" then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(existing.content, "\r?\n"))
  end

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = make_title(),
    title_pos = "left",
    footer = " <C-s> save | <C-t>/<Tab> type | q cancel ",
    footer_pos = "right",
  })
  vim.wo[win].wrap = true

  local function close_editor()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end

  local function cycle_type()
    type_idx = (type_idx % #M.COMMENT_TYPES) + 1
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_set_config(win, { title = make_title() })
    end
  end

  local function save_note()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local text = vim.trim(table.concat(lines, "\n"))
    close_editor()
    if text == "" then
      vim.notify("Empty note discarded.", vim.log.levels.INFO, { title = NOTIFY_TITLE })
      return
    end
    on_save(text, M.COMMENT_TYPES[type_idx])
  end

  vim.keymap.set({ "n", "i" }, "<C-s>", save_note, { buffer = buf, nowait = true, desc = "Save review note" })
  vim.keymap.set({ "n", "i" }, "<C-t>", cycle_type, { buffer = buf, nowait = true, desc = "Cycle note type" })
  vim.keymap.set("n", "<Tab>", cycle_type, { buffer = buf, nowait = true, desc = "Cycle note type" })
  vim.keymap.set("n", "q", close_editor, { buffer = buf, nowait = true, desc = "Cancel review note" })
  vim.keymap.set("n", "<Esc>", close_editor, { buffer = buf, nowait = true, desc = "Cancel review note" })

  vim.cmd("startinsert!")
end

--- Adds a new review note or edits the existing note at the current cursor/selection.
---@param start_line? integer
---@param end_line? integer
function M.add_or_edit_note(start_line, end_line)
  local loc = M.resolve_location(0, start_line, end_line)
  if not loc then
    vim.notify("Cannot attach note here (open a file or Diffview diff buffer).", vim.log.levels.WARN, { title = NOTIFY_TITLE })
    return
  end

  local comments = M.load_comments(loc.git_root)
  local _, existing = M.find_comment_at(comments, loc.file, loc.start_line)

  M.open_note_editor(loc, existing, function(content, comment_type)
    local entry = {
      id = existing and existing.id or nil,
      file = loc.file,
      start_line = existing and existing.start_line or loc.start_line,
      end_line = existing and existing.end_line or loc.end_line,
      side = existing and existing.side or loc.side,
      commit = existing and existing.commit or loc.commit,
      comment_type = comment_type,
      content = content,
    }
    M.upsert_comment(loc.git_root, entry)
    M.refresh_all_buffers()
    vim.notify(
      string.format("Saved [%s] note on %s:%d", comment_type:upper(), loc.file, entry.start_line),
      vim.log.levels.INFO,
      { title = NOTIFY_TITLE }
    )
  end)
end

--- Deletes the review note at the current cursor line.
function M.delete_note_at_cursor()
  local loc = M.resolve_location(0)
  if not loc then
    vim.notify("Cannot resolve file location here.", vim.log.levels.WARN, { title = NOTIFY_TITLE })
    return
  end

  local deleted = M.delete_comment_at(loc.git_root, loc.file, loc.start_line)
  if deleted then
    M.refresh_all_buffers()
    vim.notify(
      string.format("Deleted note on %s:%d", loc.file, deleted.start_line or loc.start_line),
      vim.log.levels.INFO,
      { title = NOTIFY_TITLE }
    )
  else
    vim.notify("No review note found on this line.", vim.log.levels.INFO, { title = NOTIFY_TITLE })
  end
end

-- ---------------------------------------------------------------------------
--  Phase 3: Inline Rendering Across Views (Extmarks)
-- ---------------------------------------------------------------------------

--- Defines default highlight groups for inline review notes.
function M.setup_highlights()
  vim.api.nvim_set_hl(0, "ReviewNoteInfo", { link = "DiagnosticInfo", default = true })
  vim.api.nvim_set_hl(0, "ReviewNoteIssue", { link = "DiagnosticError", default = true })
  vim.api.nvim_set_hl(0, "ReviewNoteQuestion", { link = "DiagnosticWarn", default = true })
  vim.api.nvim_set_hl(0, "ReviewNoteNit", { link = "DiagnosticHint", default = true })
  vim.api.nvim_set_hl(0, "ReviewNoteBody", { link = "Comment", default = true })
end

--- Renders inline extmarks (sign + virtual lines) for all comments matching `bufnr`.
---@param bufnr? integer Buffer handle (defaults to 0 / current buffer).
---@return integer count Number of notes rendered in this buffer.
function M.render_buffer(bufnr)
  bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
    return 0
  end

  vim.api.nvim_buf_clear_namespace(bufnr, M.NAMESPACE, 0, -1)

  local loc = M.resolve_location(bufnr, 1, 1)
  if not loc then
    return 0
  end

  local comments = M.load_comments(loc.git_root)
  if #comments == 0 then
    return 0
  end

  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if line_count == 0 then
    return 0
  end

  local rendered = 0
  for _, c in ipairs(comments) do
    local c_file = (c.file or c.path or ""):gsub("\\", "/")
    if c_file == loc.file then
      local s_line = math.max(1, math.min(line_count, c.start_line or c.line or 1))
      local e_line = math.max(s_line, c.end_line or s_line)
      local ctype = (c.comment_type or c.type or "note"):lower()
      local style = TYPE_STYLE[ctype] or TYPE_STYLE.note

      local span = e_line > s_line and string.format(" L%d-%d", s_line, e_line) or ""
      local prefix = string.format("  | [%s%s] ", ctype:upper(), span)
      local content_lines = vim.split(c.content or "", "\r?\n")

      local virt_lines = {}
      for i, text_line in ipairs(content_lines) do
        if i == 1 then
          table.insert(virt_lines, {
            { prefix, style.hl },
            { text_line, "ReviewNoteBody" },
          })
        else
          table.insert(virt_lines, {
            { "  |   ", style.hl },
            { text_line, "ReviewNoteBody" },
          })
        end
      end

      vim.api.nvim_buf_set_extmark(bufnr, M.NAMESPACE, s_line - 1, 0, {
        sign_text = style.sign,
        sign_hl_group = style.hl,
        virt_lines = virt_lines,
        virt_lines_above = false,
      })
      rendered = rendered + 1
    end
  end

  return rendered
end

--- Refreshes inline review note extmarks across all loaded buffers.
function M.refresh_all_buffers()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
      pcall(M.render_buffer, bufnr)
    end
  end
end

-- ---------------------------------------------------------------------------
--  Phase 4: Navigation, Export & Clear
-- ---------------------------------------------------------------------------

--- Resolves the active git root for review commands.
---@return string|nil
local function resolve_active_git_root()
  if M.state.git_root and vim.fn.isdirectory(M.state.git_root) == 1 then
    return M.state.git_root
  end
  return git_helpers.get_git_root(NOTIFY_TITLE)
end

--- Populates Neovim's Quickfix list with all notes from `.review-comments.json`.
---@param git_root? string
---@return integer count
function M.to_quickfix(git_root)
  git_root = git_root or resolve_active_git_root()
  if not git_root then
    return 0
  end

  local comments = M.load_comments(git_root)
  if #comments == 0 then
    vim.notify("No review notes found in .review-comments.json.", vim.log.levels.INFO, { title = NOTIFY_TITLE })
    return 0
  end

  local qf_items = {}
  for _, c in ipairs(comments) do
    local rel_file = (c.file or c.path or ""):gsub("\\", "/")
    local lnum = c.start_line or c.line or 1
    local ctype = (c.comment_type or c.type or "note"):lower()
    local content = (c.content or ""):gsub("\r?\n", " ")
    table.insert(qf_items, {
      filename = vim.fs.normalize(git_root .. "/" .. rel_file),
      lnum = lnum,
      text = string.format("[%s] %s", ctype:upper(), content),
      type = (ctype == "issue" or ctype == "error") and "E" or "W",
    })
  end

  vim.fn.setqflist(qf_items, "r")
  vim.fn.setqflist({}, "a", { title = string.format("Review Notes (%d)", #qf_items) })
  vim.cmd("copen")
  return #qf_items
end

--- Opens a picker (or Quickfix fallback) to jump to any saved review note.
function M.list_notes()
  local git_root = resolve_active_git_root()
  if not git_root then
    return
  end

  local comments = M.load_comments(git_root)
  if #comments == 0 then
    vim.notify("No review notes found in .review-comments.json.", vim.log.levels.INFO, { title = NOTIFY_TITLE })
    return
  end

  local items = {}
  for _, c in ipairs(comments) do
    local rel_file = (c.file or c.path or ""):gsub("\\", "/")
    local lnum = c.start_line or c.line or 1
    local ctype = (c.comment_type or c.type or "note"):upper()
    local summary = (c.content or ""):gsub("\r?\n", " ")
    table.insert(items, {
      text = string.format("[%s] %s:%d — %s", ctype, rel_file, lnum, summary),
      file = vim.fs.normalize(git_root .. "/" .. rel_file),
      pos = { lnum, 0 },
      lnum = lnum,
    })
  end

  local ok, snacks = pcall(require, "snacks")
  if ok and snacks.picker then
    snacks.picker({
      prompt = "Review Notes: ",
      items = items,
      format = function(item)
        return { { item.text } }
      end,
      confirm = function(picker, item)
        picker:close()
        if item and item.file then
          vim.cmd("edit " .. vim.fn.fnameescape(item.file))
          pcall(vim.api.nvim_win_set_cursor, 0, { math.max(1, item.lnum or 1), 0 })
          vim.cmd("normal! zz")
        end
      end,
    })
    return
  end

  M.to_quickfix(git_root)
end

--- Formats a list of review comments as grouped Markdown.
---@param comments table[]
---@return string
function M.format_markdown(comments)
  if not comments or #comments == 0 then
    return ""
  end

  local grouped = {}
  local files = {}
  for _, c in ipairs(comments) do
    local rel_file = (c.file or c.path or "unknown"):gsub("\\", "/")
    if not grouped[rel_file] then
      grouped[rel_file] = {}
      table.insert(files, rel_file)
    end
    table.insert(grouped[rel_file], c)
  end

  table.sort(files)

  local out = { "# Code Review Notes", "" }
  for _, rel_file in ipairs(files) do
    local list = grouped[rel_file]
    table.sort(list, function(a, b)
      return (a.start_line or a.line or 1) < (b.start_line or b.line or 1)
    end)

    table.insert(out, string.format("## `%s`", rel_file))
    for _, c in ipairs(list) do
      local s_line = c.start_line or c.line or 1
      local e_line = c.end_line or s_line
      local loc_str = e_line > s_line and string.format("L%d-%d", s_line, e_line) or string.format("L%d", s_line)
      local ctype = (c.comment_type or c.type or "note"):upper()
      local commit_str = (c.commit and c.commit ~= "") and string.format(" (commit `%s`)", c.commit:sub(1, 7)) or ""
      local body = (c.content or ""):gsub("\r?\n", "\n  ")
      table.insert(out, string.format("- **%s** `[%s]`%s: %s", loc_str, ctype, commit_str, body))
    end
    table.insert(out, "")
  end

  return table.concat(out, "\n")
end

--- Formats all review notes as Markdown and copies them to the clipboard.
---@return string|nil markdown
function M.export_markdown()
  local git_root = resolve_active_git_root()
  if not git_root then
    return nil
  end

  local comments = M.load_comments(git_root)
  if #comments == 0 then
    vim.notify("No review notes to export.", vim.log.levels.INFO, { title = NOTIFY_TITLE })
    return nil
  end

  local md = M.format_markdown(comments)
  pcall(vim.fn.setreg, "+", md)
  pcall(vim.fn.setreg, '"', md)
  vim.notify(
    string.format("Copied %d review note(s) as Markdown to clipboard.", #comments),
    vim.log.levels.INFO,
    { title = NOTIFY_TITLE }
  )
  return md
end

--- Clears all review notes in `.review-comments.json` after confirmation.
---@param skip_confirm? boolean
function M.clear_notes(skip_confirm)
  local git_root = resolve_active_git_root()
  if not git_root then
    return
  end

  local comments = M.load_comments(git_root)
  if #comments == 0 then
    vim.notify("No review notes to clear.", vim.log.levels.INFO, { title = NOTIFY_TITLE })
    return
  end

  local function do_clear()
    M.save_comments(git_root, {})
    M.refresh_all_buffers()
    vim.notify("Cleared all review notes.", vim.log.levels.INFO, { title = NOTIFY_TITLE })
  end

  if skip_confirm then
    do_clear()
    return
  end

  local choice = vim.fn.confirm(
    string.format("Clear %d review note(s) from .review-comments.json?", #comments),
    "&Yes\n&No",
    2
  )
  if choice == 1 then
    do_clear()
  end
end

return M
