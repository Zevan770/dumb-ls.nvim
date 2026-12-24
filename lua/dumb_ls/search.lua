-- Search helpers for definitions and references.
local M = {}

local function utf16_to_byte(line, character)
  local ok, byte_index = pcall(vim.str_byteindex, line, character, true)
  if ok and type(byte_index) == 'number' then
    return byte_index
  end
  return character
end

--- Extract the keyword under a UTF-16 LSP cursor position.
---@param bufnr integer
---@param line_nr integer 0-based line index
---@param character integer 0-based UTF-16 column
---@return string|nil
function M.keyword_at(bufnr, line_nr, character)
  if type(bufnr) ~= 'number' or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, line_nr, line_nr + 1, false)
  local line = lines[1]
  if not line or line == '' then
    return nil
  end

  local byte = utf16_to_byte(line, character or 0)
  if byte < 0 then
    byte = 0
  end
  if byte > #line then
    byte = #line
  end

  local ok, keyword = pcall(vim.api.nvim_buf_call, bufnr, function()
    local head = line:sub(1, byte)
    local tail = line:sub(byte + 1)
    if tail == '' then
      return vim.fn.matchstr(head, '\\k*$')
    end
    if vim.fn.matchstr(tail, '^\\k') == '' then
      return ''
    end
    return vim.fn.matchstr(head, '\\k*$') .. vim.fn.matchstr(tail, '^\\k*')
  end)
  if not ok then
    keyword = ''
  end

  if not keyword or keyword == '' then
    if byte >= #line then
      keyword = line:sub(1, byte):match('[%w_]*$') or ''
    else
      local at = line:sub(byte + 1, byte + 1)
      if not at:match('[%w_]') then
        return nil
      end
      local before = line:sub(1, byte):match('[%w_]*$') or ''
      local after = line:sub(byte + 1):match('^[%w_]*') or ''
      keyword = before .. after
    end
  end

  if keyword == '' then
    return nil
  end
  return keyword
end

return M
