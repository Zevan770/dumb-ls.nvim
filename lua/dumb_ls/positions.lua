-- Convert ripgrep byte offsets inside a match into LSP UTF-16 positions.
local M = {}

local function split_lines(text)
  local lines = {}
  local start = 1
  while true do
    local nl = text:find('\n', start, true)
    if not nl then
      lines[#lines + 1] = text:sub(start)
      break
    end
    lines[#lines + 1] = text:sub(start, nl - 1)
    start = nl + 1
  end
  return lines
end

local function utf16_col(line_text, byte_col)
  local ok, idx = pcall(vim.str_utfindex, line_text, 'utf-16', byte_col)
  if ok and type(idx) == 'number' then
    return idx
  end
  return byte_col
end

--- Map a byte offset inside a ripgrep match to a 0-based LSP line/character.
---@param lines_text string match.lines.text from rg --json
---@param first_line integer 1-based line of the first line in lines_text
---@param offset integer 0-based byte offset within lines_text
---@return { line: integer, character: integer, line_text: string }
function M.offset_to_position(lines_text, first_line, offset)
  offset = math.max(0, math.min(offset or 0, #lines_text))
  local prefix = lines_text:sub(1, offset)
  local _, newlines = prefix:gsub('\n', '')
  local last_nl = prefix:match('.*()\n') or 0
  local byte_col = offset - last_nl
  local line_text = split_lines(lines_text)[newlines + 1] or ''
  if byte_col > #line_text then
    byte_col = #line_text
  end
  return {
    line = (first_line - 1) + newlines,
    character = utf16_col(line_text, byte_col),
    line_text = line_text,
  }
end

--- Build an LSP range for a byte span inside a ripgrep match.
---@param lines_text string
---@param first_line integer
---@param start_offset integer
---@param end_offset integer
---@return lsp.Range
function M.range_from_offset(lines_text, first_line, start_offset, end_offset)
  local start_pos = M.offset_to_position(lines_text, first_line, start_offset)
  local end_pos = M.offset_to_position(lines_text, first_line, end_offset)
  return {
    start = { line = start_pos.line, character = start_pos.character },
    ['end'] = { line = end_pos.line, character = end_pos.character },
  }
end

return M
