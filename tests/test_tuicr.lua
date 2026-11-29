-- Test script for tuicr module
local uv = vim.uv or vim.loop
local fs = vim.fs

-- Get path to config root
local script_path = debug.getinfo(1).source:sub(2)
local test_dir = vim.fn.fnamemodify(script_path, ":p:h")
local config_root = vim.fn.fnamemodify(test_dir, ":h")

-- Add lua path and load module
package.path = package.path .. ";" .. fs.normalize(config_root .. "/lua/?.lua")
local tuicr = require("utils.tuicr")

print("Starting tuicr module tests...")

-- 1. Test module exports
assert(type(tuicr.setup) == "function", "tuicr.setup should be a function")
assert(type(tuicr.review_branch) == "function", "tuicr.review_branch should be a function")
assert(type(tuicr.review_worktree) == "function", "tuicr.review_worktree should be a function")
assert(type(tuicr.review_interactive) == "function", "tuicr.review_interactive should be a function")
assert(type(tuicr.export_comments) == "function", "tuicr.export_comments should be a function")
assert(type(tuicr.check_executable) == "function", "tuicr.check_executable should be a function")
assert(type(tuicr.get_theme) == "function", "tuicr.get_theme should be a function")
assert(type(tuicr.resolve_ref) == "function", "tuicr.resolve_ref should be a function")
print("PASS: module functions exported")

-- 2. Test check_executable
local notified = false
local orig_notify = vim.notify
vim.notify = function(msg, level, opts)
  notified = true
  assert(msg:find("tuicr"), "Notification should mention tuicr")
  assert(level == vim.log.levels.WARN, "Notification should be WARN level")
end

local available = tuicr.check_executable()
vim.notify = orig_notify

if vim.fn.executable("tuicr") == 0 then
  assert(available == false, "check_executable should return false when executable is missing")
  assert(notified == true, "Notification should have been sent when executable is missing")
  print("PASS: check_executable graceful warning without crashing")
else
  assert(available == true, "check_executable should return true when executable is present")
  print("PASS: check_executable detected tuicr executable")
end

-- 3. Test theme detection
vim.g.colors_name = "catppuccin-mocha"
vim.o.background = "dark"
assert(tuicr.get_theme() == "catppuccin-mocha", "Theme should map catppuccin-mocha")

vim.g.colors_name = "tokyonight-storm"
assert(tuicr.get_theme() == "tokyo-night-storm", "Theme should map tokyo-night-storm")

vim.g.tuicr_theme = "onedark"
assert(tuicr.get_theme() == "onedark", "Theme should respect vim.g.tuicr_theme override")

vim.g.tuicr_theme = "none"
assert(tuicr.get_theme() == nil, "Theme 'none' should return nil")
vim.g.tuicr_theme = nil
print("PASS: get_theme mapping and override logic")

-- 4. Test git root discovery
local root = tuicr.get_git_root()
if root then
  assert(vim.fn.isdirectory(root) == 1, "Discovered git root should be a valid directory")
  print("PASS: get_git_root returned: " .. root)

  local def_branch = tuicr.get_default_branch(root)
  assert(type(def_branch) == "string" and def_branch ~= "", "get_default_branch should return non-empty branch name")
  print("PASS: get_default_branch returned: " .. def_branch)

  local branches = tuicr.get_branches(root)
  assert(type(branches) == "table", "get_branches should return a table")
  print("PASS: get_branches returned " .. #branches .. " branch(es)")

  -- Test resolve_ref with existing HEAD and invalid branch
  local resolved_head = tuicr.resolve_ref(root, "HEAD")
  assert(resolved_head == "HEAD", "resolve_ref should resolve HEAD")

  local invalid_res = tuicr.resolve_ref(root, "non_existent_branch_xyz_123")
  assert(invalid_res == nil, "resolve_ref should return nil for non-existent branch")
  print("PASS: resolve_ref resolution")
end

-- 5. Test setup() registers user commands
tuicr.setup()
local commands = vim.api.nvim_get_commands({})
assert(commands["Tuicr"] ~= nil, ":Tuicr user command should be registered")
assert(commands["TuicrReview"] ~= nil, ":TuicrReview user command should be registered")
assert(commands["TuicrWorktree"] ~= nil, ":TuicrWorktree user command should be registered")
assert(commands["TuicrExport"] ~= nil, ":TuicrExport user command should be registered")
assert(commands["TuicrFocus"] ~= nil, ":TuicrFocus user command should be registered")
assert(commands["TuicrClose"] ~= nil, ":TuicrClose user command should be registered")
print("PASS: setup registered all user commands")

-- 6. Test JSON parsing and Quickfix mapping
local sample_json = [[
[
  {
    "id": "c1",
    "file": "lua/utils/tuicr.lua",
    "start_line": 10,
    "end_line": 12,
    "side": "new",
    "comment_type": "issue",
    "content": "Check for nil edge case"
  },
  {
    "id": "c2",
    "file": "lua/config/keymaps.lua",
    "start_line": 280,
    "side": "new",
    "comment_type": "note",
    "content": "Clean keymap definition"
  }
]
]]

local ok, comments = pcall(vim.json.decode, sample_json)
assert(ok and #comments == 2, "JSON decode should succeed and parse 2 comments")

local qf_items = {}
for _, c in ipairs(comments) do
  table.insert(qf_items, {
    filename = c.file,
    lnum = c.start_line,
    text = string.format("[%s] %s", (c.comment_type or "note"):upper(), c.content),
  })
end
assert(#qf_items == 2, "Should have 2 quickfix items")
assert(qf_items[1].lnum == 10, "First quickfix item line number should be 10")
assert(qf_items[1].text == "[ISSUE] Check for nil edge case", "Text should be formatted correctly")
print("PASS: JSON parsing and Quickfix mapping logic")

print("All tuicr tests passed successfully!")
