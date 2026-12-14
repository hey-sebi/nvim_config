-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- or: ~/.local/share/nvim/lazy/LazyVim/lua/lazyvim/config/keymaps.lua (-nix systems)
-- or: C:\Users\<YourUsername>\AppData\Local\nvim-data\lazy\LazyVim\lua\lazyvim\config\keymaps.lua
-- Add any additional keymaps here
-- Modes:
--   n:     normal mode
--   i:     insert mode
--   v:     visual mode
--   V:     visual line mode
--   <C-v>: visual block mode
--   x:     all visual modes

-- ---------------------------------------------
--  Unset predefined keybindings that I don't
--  use or want to use for other purposes
-- ---------------------------------------------

-- defaults to "save buffer"
vim.keymap.set({ "n", "i", "v" }, "<C-s>", "<Nop>")

-- ---------------------------------------------
--  Code editing
-- ---------------------------------------------
-- Move selected lines in visual mode and reindent
vim.keymap.set("v", "J", ":m '>+1<CR>gv=gv")
vim.keymap.set("v", "K", ":m '<-2<CR>gv=gv")

-- Search/replace prefilled with word or selection
vim.keymap.set("x", "<leader>rr", [["yy:%s/<C-r>y/]])

-- Sets the search pattern to the current word and immediately triggers 'cgn'
vim.keymap.set(
  "n",
  "<leader>rc",
  [[:let @/ = '\<' . expand('<cword>') . '\>'<CR>:set hlsearch<CR>cgn]],
  { silent = true }
)

-- Sets the search pattern to the currently selected text and triggers 'cgn' on that selection
vim.keymap.set("x", "<leader>rc", [["yy:let @/ = '\V' . escape(@", '/\')<CR>:set hlsearch<CR>cgn]], { silent = true })

-- ---------------------------------------------
--  Quality of life
-- ---------------------------------------------
-- Global Memo / Cheat Sheet scratchpad (persisted to ~/memo.md)
-- Complements LazyVim's project-specific scratch buffer (<leader>.)
vim.keymap.set("n", "<leader>,", function()
  Snacks.scratch({
    file = vim.fs.normalize("~/memo.md"),
    name = "Memo",
    ft = "markdown",
    autowrite = true,
    win = {
      width = 0.8,
      height = 0.75,
      border = "rounded",
      title = " Memo / Cheat Sheet (~/memo.md) ",
      title_pos = "center",
      wo = {
        number = true,
        relativenumber = false,
        wrap = true,
        cursorline = true,
        spell = false,
      },
    },
  })
end, { desc = "Toggle Global Memo / Scratchpad" })

-- Recenter after C-d or C-u
vim.keymap.set("n", "<C-d>", "<C-d>zz", { desc = "Scroll down and recenter" })
vim.keymap.set("n", "<C-u>", "<C-u>zz", { desc = "Scroll up and recenter" })

-- Recenter after moving to next or previous search result
vim.keymap.set("n", "n", "nzzzv")
vim.keymap.set("n", "N", "Nzzzv")

-- Paste without losing the paste buffer content
vim.keymap.set("x", "<leader>p", [["_dP]])

-- Reindent paragraph and then return to the same line we started in.
-- Uses the mark 't'
vim.keymap.set("n", "=ap", "mt=ap't")

-- Search (grep) in the directory of the buffer that is currently open
vim.keymap.set("n", "<leader>sf", function()
  -- Get directory of the current active buffer
  local current_dir = vim.fn.expand("%:p:h")

  -- Fallback to project root if the buffer has no valid path
  if current_dir == "" then
    current_dir = vim.fn.getcwd()
  end

  require("snacks").picker.grep({
    dirs = { current_dir },
    title = "Grep in Buffer Dir: " .. vim.fn.fnamemodify(current_dir, ":t"),
  })
end, { desc = "Grep in Buffer Directory" })

-- ---------------------------------------------
--  Backports
-- ---------------------------------------------
-- Neovim 0.13 line text objects:
--   al: "all lines" (entire buffer, linewise)
--   il: "inner line" (current line without leading/trailing whitespace, charwise)

-- 'al' text object (all lines / entire buffer)
-- Enables: val (select all), dal (delete all), yal (yank all), cal (change all), >al, =al, etc.
vim.keymap.set({ "x", "o" }, "al", function()
  vim.cmd("normal! ggVG")
end, { desc = "All lines (entire buffer)" })

-- 'il' text object (inner line, excluding leading & trailing whitespace)
-- Enables: vil (select text), dil (delete text), yil (yank text), cil (change text)
vim.keymap.set({ "x", "o" }, "il", function()
  local line = vim.api.nvim_get_current_line()
  local first = line:find("%S")
  if not first then
    return
  end
  local last = line:match("^.*%S()") - 1
  local row = vim.api.nvim_win_get_cursor(0)[1]

  local m = vim.fn.mode()
  if m == "V" or m == "\22" then
    vim.cmd("normal! v")
  elseif m ~= "v" then
    vim.api.nvim_win_set_cursor(0, { row, first - 1 })
    vim.cmd("normal! v")
  else
    vim.api.nvim_win_set_cursor(0, { row, first - 1 })
    vim.cmd("normal! o")
  end
  vim.api.nvim_win_set_cursor(0, { row, last - 1 })
end, { desc = "Inner line" })

-- ---------------------------------------------
--  Files
-- ---------------------------------------------
vim.keymap.set({ "n", "x" }, "<leader>fs", function()
  local bufname = vim.api.nvim_buf_get_name(0)
  if bufname ~= "" then
    vim.cmd("w")
    return
  end

  vim.ui.input({
    prompt = "Save file as: ",
    completion = "file",
  }, function(input)
    if not input or input:match("^%s*$") then
      return
    end
    local dir = vim.fs.dirname(input)
    if dir and dir ~= "" and dir ~= "." and vim.fn.isdirectory(dir) == 0 then
      vim.fn.mkdir(dir, "p")
    end
    local ok, err = pcall(vim.cmd, "write " .. vim.fn.fnameescape(input))
    if not ok then
      vim.notify(err, vim.log.levels.ERROR)
    end
  end)
end, { desc = "Save file" })
vim.keymap.set({ "n", "x" }, "<leader>fS", "<cmd>!silent wa<cr>", { desc = "Save all files" })
vim.keymap.set("n", "<leader>fo", ":e ", { desc = "Open file (Root Dir)", silent = false })

if not vim.g.vscode then
  vim.keymap.set("n", "<leader>fO", ":e %:h/", { desc = "Open file (cwd)", silent = false })
end

local file_pick = require("utils.file_pickers")
local ctx = file_pick.ctx_lazyvim_snacks()
-- prefills the picker with a filename without file ending
vim.keymap.set("n", "<leader>fm", function()
  -- mnemonic: file matches
  file_pick.open_basename(ctx, { add_dot = false })
end, { desc = "Find files: basename" })

-- prefills the picker with a filename without file ending, current working dir
vim.keymap.set("n", "<leader>fM", function()
  -- true directory scoping via Snacks `cwd`
  file_pick.open_dir_scoped(ctx, { add_dot = false, force_cwd = true })
end, { desc = "Find files: basename (cwd=dir)" })

-- ---------------------------------------------
--  List navigation
-- ---------------------------------------------

-- Navigate Quickfix list
vim.keymap.set("n", "<leader>jn", "<cmd>cn<CR>", { desc = "Quickfix Next" })
vim.keymap.set("n", "<leader>jp", "<cmd>cp<CR>", { desc = "Quickfix Prev" })
vim.keymap.set("n", "<leader>jo", "<cmd>copen<CR>", { desc = "Quickfix Open" })
vim.keymap.set("n", "<leader>jc", "<cmd>cclose<CR>", { desc = "Quickfix Close" })

-- Navigate Location list
if not vim.g.vscode then
  vim.keymap.set("n", "<leader>ln", "<cmd>lnext<CR>", { desc = "Loclist Next" })
  vim.keymap.set("n", "<leader>lp", "<cmd>lprev<CR>", { desc = "Loclist Prev" })
  vim.keymap.set("n", "<leader>lo", "<cmd>lopen<CR>", { desc = "Loclist Open" })
  vim.keymap.set("n", "<leader>lc", "<cmd>lclose<CR>", { desc = "Loclist Close" })
end

-- ---------------------------------------------
--  LuaSnip jumps
-- ---------------------------------------------
if not vim.g.vscode then
  local lsc = require("utils.luasnip_customization")

  -- Optional alternative keys (Tab/S-Tab handled by blink)
  vim.keymap.set({ "i", "s" }, "<C-n>", lsc.expand_or_jump, { silent = true })
  vim.keymap.set({ "i", "s" }, "<C-p>", lsc.jump_if_jumpable, { silent = true })
end
-- ---------------------------------------------------------------------------
--  C++: Switch between header/source and Implement functions
-- ---------------------------------------------------------------------------
if not vim.g.vscode then
  local cpp_switch = require("utils.cpp_switch")
  vim.keymap.set("n", "<leader>fa", cpp_switch.switch_smart, { desc = "Switch between header/source" })
  vim.keymap.set("n", "<leader>fA", cpp_switch.switch_smart_vsplit, { desc = "Switch header/source in vertical split" })

  local cpp_implement = require("utils.cpp_implement")
  vim.keymap.set("n", "<leader>ci", function()
    cpp_implement.smart_action()
  end, { desc = "C++ Implement / Declare (smart)" })

  vim.keymap.set("x", "<leader>ci", function()
    local start_line = math.min(vim.fn.line("v"), vim.fn.line("."))
    local end_line = math.max(vim.fn.line("v"), vim.fn.line("."))
    vim.cmd("normal! \27")
    cpp_implement.smart_action(start_line, end_line)
  end, { desc = "C++ Implement / Declare selected (smart)" })
end
-- ---------------------------------------------------------------------------
--  Yanky customization
-- ---------------------------------------------------------------------------
vim.keymap.set("n", "<leader>yn", "]y", { desc = "Yank ring next" })
vim.keymap.set("n", "<leader>np", "[y", { desc = "Yank ring previous" })

-- ---------------------------------------------------------------------------
--  Copy and display buffer paths
-- ---------------------------------------------------------------------------
local pathclip = require("utils.copy_buffer_path")

vim.keymap.set("n", "<leader>fpa", pathclip.copy_buffer_abs, { desc = "Copy Absolute Path (Buffer)" })
vim.keymap.set("n", "<leader>fpr", pathclip.copy_buffer_rel, { desc = "Copy Relative Path (Buffer)" })
vim.keymap.set("n", "<leader>fps", pathclip.show_buffer_rel, { desc = "Show relative path (Buffer)" })

-- ---------------------------------------------------------------------------
--  Text manipulation
-- ---------------------------------------------------------------------------

-- whitespaces
local text = require("utils.text")
vim.keymap.set("n", "<leader>ctw", function()
  text.trim_trailing_whitespace()
end, { desc = "Trim trailing whitespace" })

-- Doxygen: toggle block <-> /// comments
vim.keymap.set("n", "<leader>ctd", function()
  require("utils.doxygen_toggle").toggle()
end, { desc = "Toggle Doxygen comment style" })

vim.keymap.set("x", "<leader>ctd", function()
  require("utils.doxygen_toggle").toggle()
end, { desc = "Toggle Doxygen comment style (selection)" })

-- ---------------------------------------------------------------------------
--  File follow mode
-- ---------------------------------------------------------------------------
if not vim.g.vscode then
  local follow_mode = require("utils.follow_mode")

  vim.keymap.set("n", "<leader>bf", function()
    follow_mode.toggle(0)
  end, { desc = "Toggle Follow Mode (buffer)" })
end

-- ---------------------------------------------------------------------------
--  TUICR Code Review
-- ---------------------------------------------------------------------------
if not vim.g.vscode then
  local tuicr = require("utils.tuicr")
  tuicr.setup()

  vim.keymap.set("n", "<leader>gr", function()
    tuicr.review_branch()
  end, { desc = "Git Review (Branch vs Target)" })

  vim.keymap.set("n", "<leader>gR", function()
    tuicr.review_worktree()
  end, { desc = "Git Review (Worktree / Uncommitted)" })
end

-- ---------------------------------------------------------------------------
--  Diffview Dual-Tab Code Review
-- ---------------------------------------------------------------------------
if not vim.g.vscode then
  local review = require("utils.review")
  review.setup()

  vim.keymap.set("n", "<leader>rvs", function()
    review.start()
  end, { desc = "Review Start (Diffview Range Picker)" })

  vim.keymap.set("n", "<leader>rvt", function()
    review.toggle_view()
  end, { desc = "Review Toggle (Range Diff <-> Commit History)" })

  vim.keymap.set("n", "<leader>rvq", function()
    review.close()
  end, { desc = "Review Close" })

  vim.keymap.set("n", "<leader>rvn", function()
    review.add_or_edit_note()
  end, { desc = "Review Note (Add / Edit at line)" })

  vim.keymap.set("x", "<leader>rvn", function()
    local l1 = vim.fn.line("v")
    local l2 = vim.fn.line(".")
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    review.add_or_edit_note(l1, l2)
  end, { desc = "Review Note (Add / Edit for selection)" })

  vim.keymap.set("n", "<leader>rvd", function()
    review.delete_note_at_cursor()
  end, { desc = "Review Note Delete (at line)" })

  vim.keymap.set("n", "<leader>rvl", function()
    review.list_notes()
  end, { desc = "Review Notes List (Picker / Quickfix)" })

  vim.keymap.set("n", "<leader>rve", function()
    review.export_markdown()
  end, { desc = "Review Notes Export (Markdown to Clipboard)" })

  vim.keymap.set("n", "<leader>rvX", function()
    review.clear_notes()
  end, { desc = "Review Notes Clear" })
end

-- ---------------------------------------------------------------------------
--  Load VSCode keymaps if relevant
-- ---------------------------------------------------------------------------
if vim.g.vscode then
  require("config.vscode-keymaps")
end
