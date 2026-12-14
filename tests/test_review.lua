-- Test script for review module (Phase 1)
local fs = vim.fs

-- Get path to config root
local script_path = debug.getinfo(1).source:sub(2)
local test_dir = vim.fn.fnamemodify(script_path, ":p:h")
local config_root = vim.fn.fnamemodify(test_dir, ":h")

-- Add lua path and load module
package.path = package.path .. ";" .. fs.normalize(config_root .. "/lua/?.lua")
local review = require("utils.review")
local git_helpers = require("utils.git_helpers")

print("Starting review module tests...")

-- 1. Test module exports
assert(type(review.setup) == "function", "review.setup should be a function")
assert(type(review.start) == "function", "review.start should be a function")
assert(type(review.toggle_view) == "function", "review.toggle_view should be a function")
assert(type(review.close) == "function", "review.close should be a function")
assert(type(review.build_ranges) == "function", "review.build_ranges should be a function")
assert(type(review.build_range_candidates) == "function", "review.build_range_candidates should be a function")
assert(type(review.pick_range) == "function", "review.pick_range should be a function")
assert(type(review.is_active) == "function", "review.is_active should be a function")
print("PASS: module functions exported")

-- 2. Test build_ranges
local r_single = review.build_ranges("main")
assert(r_single.diff_range == "main...HEAD", "Single ref should produce merge-base diff range")
assert(r_single.history_range == "main..HEAD", "Single ref should produce two-dot history range")

local r_triple = review.build_ranges("origin/main...feature")
assert(r_triple.diff_range == "origin/main...feature", "Triple-dot range should preserve diff_range")
assert(r_triple.history_range == "origin/main..feature", "Triple-dot range should convert to two-dot history_range")

local r_double = review.build_ranges("HEAD~3..HEAD")
assert(r_double.diff_range == "HEAD~3..HEAD", "Double-dot range should preserve diff_range")
assert(r_double.history_range == "HEAD~3..HEAD", "Double-dot range should preserve history_range")

local r_worktree = review.build_ranges("worktree")
assert(r_worktree.diff_range == "WORKTREE", "Worktree should normalize to WORKTREE")
assert(r_worktree.history_range == nil, "Worktree should have nil history_range")

local r_wt_base = review.build_ranges("WT:origin/develop")
assert(r_wt_base.diff_range == "origin/develop", "WT:ref should set diff_range to single ref")
assert(r_wt_base.history_range == "origin/develop..HEAD", "WT:ref should set history_range to ref..HEAD")
print("PASS: build_ranges logic")

-- 3. Test build_range_candidates and orient_range on current repo
local root = git_helpers.get_git_root()
if root then
  local candidates = review.build_range_candidates(root)
  assert(type(candidates) == "table" and #candidates >= 6, "build_range_candidates should return default presets")
  assert(candidates[1].range:match("^WT:") ~= nil, "First preset should be WT:<default_target>")
  assert(candidates[3].range == "WORKTREE", "Third preset should be WORKTREE")
  print("PASS: build_range_candidates returned " .. #candidates .. " candidate(s)")

  -- orient_range with HEAD~1 should be outgoing (HEAD ahead of HEAD~1 -> HEAD~1...HEAD)
  local prev_exists = vim.fn.system({ "git", "-C", root, "rev-parse", "--verify", "HEAD~1" })
  if vim.v.shell_error == 0 then
    local oriented = review.orient_range(root, "HEAD~1")
    assert(oriented.diff_range == "HEAD~1...HEAD", "HEAD~1 should orient as HEAD~1...HEAD")
    assert(oriented.incoming == false, "HEAD~1 should not be marked incoming")
    print("PASS: orient_range verified on HEAD~1")
  end
end

-- 4. Test setup() registers user commands
review.setup()
local commands = vim.api.nvim_get_commands({})
assert(commands["ReviewStart"] ~= nil, ":ReviewStart user command should be registered")
assert(commands["ReviewToggle"] ~= nil, ":ReviewToggle user command should be registered")
assert(commands["ReviewClose"] ~= nil, ":ReviewClose user command should be registered")
assert(commands["ReviewNote"] ~= nil, ":ReviewNote user command should be registered")
assert(commands["ReviewNoteDelete"] ~= nil, ":ReviewNoteDelete user command should be registered")
assert(commands["ReviewRefresh"] ~= nil, ":ReviewRefresh user command should be registered")
assert(commands["ReviewList"] ~= nil, ":ReviewList user command should be registered")
assert(commands["ReviewQuickfix"] ~= nil, ":ReviewQuickfix user command should be registered")
assert(commands["ReviewExportMd"] ~= nil, ":ReviewExportMd user command should be registered")
assert(commands["ReviewClear"] ~= nil, ":ReviewClear user command should be registered")
print("PASS: setup registered all user commands")

-- 5. Test toggle_view() and close() with real tabpages
local initial_tab = vim.api.nvim_get_current_tabpage()
vim.cmd("tabnew")
local tab_diff = vim.api.nvim_get_current_tabpage()
vim.cmd("tabnew")
local tab_history = vim.api.nvim_get_current_tabpage()

review.state = {
  git_root = root,
  diff_range = "main...HEAD",
  history_range = "main..HEAD",
  diff_tab = tab_diff,
  history_tab = tab_history,
}
assert(review.is_active() == true, "Review session should report active")

vim.api.nvim_set_current_tabpage(tab_diff)
review.toggle_view()
assert(vim.api.nvim_get_current_tabpage() == tab_history, "toggle_view should switch from diff_tab to history_tab")

review.toggle_view()
assert(vim.api.nvim_get_current_tabpage() == tab_diff, "toggle_view should switch back from history_tab to diff_tab")

review.close(true)
assert(review.is_active() == false, "Review session should be inactive after close()")
assert(vim.api.nvim_tabpage_is_valid(initial_tab), "Initial tab should remain valid")
print("PASS: toggle_view and close tab lifecycle")

-- 6. Test resolve_location on normal and diffview:// buffers
if root then
  local dv_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(dv_buf, 0, -1, false, { "line 1", "line 2", "line 3" })
  vim.api.nvim_buf_set_name(dv_buf, "diffview:///" .. root .. "/.git/abc1234/lua/utils/review.lua")
  local dv_loc = review.resolve_location(dv_buf, 2, 3)
  assert(dv_loc ~= nil, "resolve_location should parse diffview:// URI")
  assert(dv_loc.file == "lua/utils/review.lua", "Expected repo-relative path, got: " .. tostring(dv_loc.file))
  assert(dv_loc.start_line == 2 and dv_loc.end_line == 3, "Expected line span 2..3")
  assert(dv_loc.side == "old", "diffview:// buffer should resolve side='old'")
  assert(dv_loc.commit == "abc1234", "diffview:// commit hash should be captured")
  vim.api.nvim_buf_delete(dv_buf, { force = true })

  local idx_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(idx_buf, "diffview:///" .. root .. "/.git/:0:/lua/plugins/git.lua")
  local idx_loc = review.resolve_location(idx_buf, 10, 10)
  assert(idx_loc ~= nil and idx_loc.file == "lua/plugins/git.lua", "Should parse :0: index diffview URI")
  assert(idx_loc.commit == nil, "Index slot :0: should not be recorded as a commit hash")
  vim.api.nvim_buf_delete(idx_buf, { force = true })
  print("PASS: resolve_location for diffview:// buffers")
end

-- 7. Test .review-comments.json CRUD in an isolated temp dir
local tmp_dir = vim.fn.tempname()
vim.fn.mkdir(tmp_dir, "p")

local _, saved1 = review.upsert_comment(tmp_dir, {
  file = "lua/utils/review.lua",
  start_line = 12,
  end_line = 15,
  side = "new",
  comment_type = "issue",
  content = "Handle edge case",
})
assert(saved1.id ~= nil and saved1.id ~= "", "Saved comment should have generated id")

local loaded = review.load_comments(tmp_dir)
assert(#loaded == 1, "Should load 1 comment from .review-comments.json")

local idx, found = review.find_comment_at(loaded, "lua/utils/review.lua", 14)
assert(idx == 1 and found ~= nil and found.content == "Handle edge case", "find_comment_at should match within line span")

-- Update existing comment by id
review.upsert_comment(tmp_dir, {
  id = saved1.id,
  file = "lua/utils/review.lua",
  start_line = 12,
  end_line = 15,
  side = "new",
  comment_type = "note",
  content = "Updated note",
})
loaded = review.load_comments(tmp_dir)
assert(#loaded == 1 and loaded[1].content == "Updated note" and loaded[1].comment_type == "note", "upsert should update existing id")

local deleted, remaining = review.delete_comment_at(tmp_dir, "lua/utils/review.lua", 13)
assert(deleted ~= nil and deleted.id == saved1.id, "delete_comment_at should return deleted comment")
assert(#remaining == 0 and #review.load_comments(tmp_dir) == 0, "Remaining comments should be empty")

vim.fn.delete(tmp_dir, "rf")
print("PASS: .review-comments.json CRUD operations")

-- 8. Test inline extmark rendering across diffview:// buffers
local render_repo = vim.fn.tempname()
vim.fn.mkdir(render_repo .. "/.git", "p")
review.upsert_comment(render_repo, {
  file = "src/main.lua",
  start_line = 2,
  end_line = 3,
  side = "old",
  comment_type = "issue",
  content = "Line one\nLine two",
})

local render_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(render_buf, 0, -1, false, { "a", "b", "c", "d" })
vim.api.nvim_buf_set_name(render_buf, "diffview:///" .. render_repo:gsub("\\", "/") .. "/.git/HEAD/src/main.lua")

local count = review.render_buffer(render_buf)
assert(count == 1, "render_buffer should render 1 extmark, got " .. tostring(count))

local marks = vim.api.nvim_buf_get_extmarks(render_buf, review.NAMESPACE, 0, -1, { details = true })
assert(#marks == 1, "Expected 1 extmark in buffer namespace")
assert(marks[1][2] == 1, "Extmark should be on 0-based line 1 (1-based line 2)")
assert(marks[1][4].sign_text:find("!") ~= nil, "Issue note should have '!' sign_text")
assert(#marks[1][4].virt_lines == 2, "Two-line note should produce 2 virtual lines")

review.delete_comment_at(render_repo, "src/main.lua", 2)
local count_after = review.render_buffer(render_buf)
assert(count_after == 0, "render_buffer should clear extmarks after comment deletion")

vim.api.nvim_buf_delete(render_buf, { force = true })
vim.fn.delete(render_repo, "rf")
print("PASS: inline extmark rendering and clearing")

-- 9. Test Markdown export formatting & Quickfix population
local md = review.format_markdown({
  {
    file = "b.lua",
    start_line = 20,
    end_line = 20,
    comment_type = "note",
    content = "Second file",
  },
  {
    file = "a.lua",
    start_line = 12,
    end_line = 15,
    comment_type = "issue",
    commit = "abcdef123456",
    content = "Fix nil check",
  },
  {
    file = "a.lua",
    start_line = 3,
    end_line = 3,
    comment_type = "nit",
    content = "Rename var",
  },
})
assert(md:find("## `a.lua`", 1, true) < md:find("## `b.lua`", 1, true), "Files should be sorted alphabetically")
assert(md:find("**L3** `[NIT]`", 1, true) < md:find("**L12-15** `[ISSUE]`", 1, true), "Notes within a file should be sorted by line")
assert(md:find("(commit `abcdef1`)", 1, true) ~= nil, "Commit hash should be shortened to 7 chars")

local qf_repo = vim.fn.tempname()
vim.fn.mkdir(qf_repo, "p")
review.upsert_comment(qf_repo, {
  file = "init.lua",
  start_line = 5,
  comment_type = "issue",
  content = "Check startup",
})
local qf_count = review.to_quickfix(qf_repo)
assert(qf_count == 1, "to_quickfix should populate 1 item")
local qf_list = vim.fn.getqflist()
assert(#qf_list == 1 and qf_list[1].lnum == 5 and qf_list[1].text:find("[ISSUE]", 1, true) ~= nil, "Quickfix entry should match note")
vim.cmd("cclose")
vim.fn.delete(qf_repo, "rf")
print("PASS: Markdown formatting and Quickfix export")

-- 10. Test render_buffer on a non-git file produces no notifications
local non_git_dir = vim.fn.tempname()
vim.fn.mkdir(non_git_dir, "p")
local non_git_file = non_git_dir .. "/notes.md"
local f = assert(io.open(non_git_file, "w"))
f:write("# Hello\n")
f:close()

local notify_calls = 0
local orig_notify = vim.notify
vim.notify = function()
  notify_calls = notify_calls + 1
end

local orig_cwd = vim.fn.getcwd()
vim.cmd("cd " .. vim.fn.fnameescape(non_git_dir))
local non_git_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(non_git_buf, non_git_file)
vim.api.nvim_buf_set_lines(non_git_buf, 0, -1, false, { "# Hello" })
local rendered_non_git = review.render_buffer(non_git_buf)
vim.cmd("cd " .. vim.fn.fnameescape(orig_cwd))
vim.notify = orig_notify

assert(rendered_non_git == 0, "Non-git buffer should render 0 notes")
assert(notify_calls == 0, "render_buffer on non-git file should not emit notifications, got " .. notify_calls)
vim.api.nvim_buf_delete(non_git_buf, { force = true })
vim.fn.delete(non_git_dir, "rf")
print("PASS: render_buffer on non-git file is silent")

print("All review tests passed!")
