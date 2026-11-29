local M = {}

--- Check if a line belongs to a markdown table (starts with optional whitespace and pipe)
local function is_table_line(line)
  return line and line:match("^%s*|") ~= nil
end

--- Find the start and end line indices (1-based, inclusive) of the table surrounding `line_nr`
function M.get_table_bounds(bufnr, line_nr)
  bufnr = (bufnr == 0 or bufnr == nil) and vim.api.nvim_get_current_buf() or bufnr
  local total = vim.api.nvim_buf_line_count(bufnr)
  if line_nr < 1 or line_nr > total then
    return nil, nil
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, total, false)
  if not is_table_line(lines[line_nr]) then
    return nil, nil
  end

  local s = line_nr
  while s > 1 and is_table_line(lines[s - 1]) do
    s = s - 1
  end

  local e = line_nr
  while e < total and is_table_line(lines[e + 1]) do
    e = e + 1
  end

  return s, e
end

--- Wrap a 1-based line range [start_line, end_line] with Typst landscape blocks.
--- Optionally injects compact font size and table cell padding.
function M.wrap_landscape(bufnr, start_line, end_line, include_compact)
  bufnr = (bufnr == 0 or bufnr == nil) and vim.api.nvim_get_current_buf() or bufnr

  local open_block = {
    "```{=typst}",
    "#set page(flipped: true)",
  }
  if include_compact then
    table.insert(open_block, "#show figure.where(kind: table): set text(size: 8.5pt)")
    table.insert(open_block, "#set table(inset: (x: 3pt, y: 3.5pt))")
  end
  table.insert(open_block, "```")
  table.insert(open_block, "")

  local close_block = {
    "",
    "```{=typst}",
    "#set page(flipped: false)",
    "```",
  }

  -- Insert closing block first so line indexing for start_line remains unchanged
  vim.api.nvim_buf_set_lines(bufnr, end_line, end_line, false, close_block)
  vim.api.nvim_buf_set_lines(bufnr, start_line - 1, start_line - 1, false, open_block)

  vim.notify("Wrapped table in Typst landscape orientation", vim.log.levels.INFO, { title = "Markdown Table" })
end

--- Insert Typst compact styling rules above line_nr (1-based)
function M.insert_compact_styling(bufnr, line_nr)
  bufnr = (bufnr == 0 or bufnr == nil) and vim.api.nvim_get_current_buf() or bufnr
  local block = {
    "```{=typst}",
    "#show figure.where(kind: table): set text(size: 8.5pt)",
    "#set table(inset: (x: 3pt, y: 3.5pt))",
    "```",
    "",
  }
  vim.api.nvim_buf_set_lines(bufnr, line_nr - 1, line_nr - 1, false, block)
  vim.notify("Inserted Typst compact table styling", vim.log.levels.INFO, { title = "Markdown Table" })
end

--- Insert a full wide table template at line_nr (1-based)
function M.insert_wide_table_template(bufnr, line_nr)
  bufnr = (bufnr == 0 or bufnr == nil) and vim.api.nvim_get_current_buf() or bufnr
  local template = {
    "```{=typst}",
    "#set page(flipped: true)",
    "#show figure.where(kind: table): set text(size: 8.5pt)",
    "#set table(inset: (x: 3pt, y: 3.5pt))",
    "```",
    "",
    "| Col 1 | Col 2 | Col 3 | Col 4 | Col 5 | Col 6 |",
    "|:------|:------|:------|:------|:------|:------|",
    "| Val 1 | Val 2 | Val 3 | Val 4 | Val 5 | Val 6 |",
    "",
    "```{=typst}",
    "#set page(flipped: false)",
    "```",
  }
  vim.api.nvim_buf_set_lines(bufnr, line_nr - 1, line_nr - 1, false, template)
  vim.notify("Inserted Wide Table template (Landscape + Compact)", vim.log.levels.INFO, { title = "Markdown Table" })
end

--- Interactive helper function triggered via <leader>ct / <leader>cT or :MarkdownTable
function M.table_action()
  local bufnr = vim.api.nvim_get_current_buf()
  local mode = vim.api.nvim_get_mode().mode

  if mode:find("[vV\22]") then
    local lstart = vim.fn.line("v")
    local lend = vim.fn.line(".")
    if lstart > lend then
      lstart, lend = lend, lstart
    end

    -- Clear visual selection
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)

    local choices = {
      "Wrap selection in Landscape (Typst)",
      "Wrap selection in Landscape + Compact font (8.5pt)",
    }

    vim.ui.select(choices, { prompt = "Markdown Table Action (Visual):" }, function(choice, idx)
      if not choice then
        return
      end
      if idx == 1 then
        M.wrap_landscape(bufnr, lstart, lend, false)
      elseif idx == 2 then
        M.wrap_landscape(bufnr, lstart, lend, true)
      end
    end)
    return
  end

  -- Normal mode
  local curr_line = vim.fn.line(".")
  local s, e = M.get_table_bounds(bufnr, curr_line)

  if s and e then
    local choices = {
      "Wrap current table in Landscape (Typst)",
      "Wrap current table in Landscape + Compact font (8.5pt)",
      "Insert Compact table styling above (Typst)",
    }

    vim.ui.select(choices, { prompt = "Markdown Table Action (Table detected):" }, function(choice, idx)
      if not choice then
        return
      end
      if idx == 1 then
        M.wrap_landscape(bufnr, s, e, false)
      elseif idx == 2 then
        M.wrap_landscape(bufnr, s, e, true)
      elseif idx == 3 then
        M.insert_compact_styling(bufnr, s)
      end
    end)
  else
    local choices = {
      "Insert Wide Table template (Landscape + Compact styling + 6 cols)",
      "Insert empty Landscape block wrapper",
      "Insert Compact table styling (Typst 8.5pt font + 3pt padding)",
    }

    vim.ui.select(choices, { prompt = "Markdown Table Action:" }, function(choice, idx)
      if not choice then
        return
      end
      if idx == 1 then
        M.insert_wide_table_template(bufnr, curr_line)
      elseif idx == 2 then
        M.wrap_landscape(bufnr, curr_line, curr_line, false)
      elseif idx == 3 then
        M.insert_compact_styling(bufnr, curr_line)
      end
    end)
  end
end

return M
