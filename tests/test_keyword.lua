local MiniTest = require('mini.test')
local expect = MiniTest.expect

local search = require('dumb_ls.search')

local T = MiniTest.new_set()

local function with_buffer(lines, setup, f)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  if setup then
    setup(bufnr)
  end
  local ok, result = pcall(f, bufnr)
  vim.api.nvim_buf_delete(bufnr, { force = true })
  if not ok then
    error(result)
  end
  return result
end

T['keyword_at extracts word around cursor'] = function()
  local line = 'local foo_bar = baz'
  with_buffer({ line }, nil, function(buf)
    expect.equality(search.keyword_at(buf, 0, 7), 'foo_bar')
    expect.equality(search.keyword_at(buf, 0, 11), 'foo_bar')
    expect.equality(search.keyword_at(buf, 0, 16), 'baz')
  end)
end

T['keyword_at respects buffer iskeyword'] = function()
  local line = 'my-func()'
  with_buffer({ line }, function(buf)
    vim.bo[buf].iskeyword = '@,48-57,_,192-255,-'
  end, function(buf)
    expect.equality(search.keyword_at(buf, 0, 4), 'my-func')
  end)
  with_buffer({ line }, nil, function(buf)
    expect.equality(search.keyword_at(buf, 0, 4), 'func')
  end)
end

T['keyword_at converts UTF-16 positions after multibyte text'] = function()
  local line = 'a😀 名字x'
  with_buffer({ line }, nil, function(buf)
    expect.equality(search.keyword_at(buf, 0, 5), '名字x')
    expect.equality(search.keyword_at(buf, 0, 3), nil)
  end)
end

T['keyword_at handles EOL and empty buffers'] = function()
  with_buffer({ 'foo' }, nil, function(buf)
    expect.equality(search.keyword_at(buf, 0, 3), 'foo')
  end)
  with_buffer({ '' }, nil, function(buf)
    expect.equality(search.keyword_at(buf, 0, 0), nil)
  end)
  with_buffer({ 'foo' }, nil, function(buf)
    expect.equality(search.keyword_at(buf, 5, 0), nil)
  end)
end

T['keyword_at returns nil on whitespace and missing buffer'] = function()
  with_buffer({ 'local   foo' }, nil, function(buf)
    expect.equality(search.keyword_at(buf, 0, 6), nil)
  end)
  expect.equality(search.keyword_at(999999, 0, 0), nil)
end

return T
