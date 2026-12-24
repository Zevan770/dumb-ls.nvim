local MiniTest = require('mini.test')
local expect = MiniTest.expect

local search = require('dumb_ls.search')

local T = MiniTest.new_set({
  hooks = {
    post_case = function()
      for _, dir in ipairs(_G.__dumb_ls_test_dirs or {}) do
        vim.fn.delete(dir, 'rf')
      end
      _G.__dumb_ls_test_dirs = {}
    end,
  },
})

local function make_workspace(files)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  _G.__dumb_ls_test_dirs = _G.__dumb_ls_test_dirs or {}
  _G.__dumb_ls_test_dirs[#_G.__dumb_ls_test_dirs + 1] = dir
  for rel, content in pairs(files) do
    local path = dir .. '/' .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
    local lines = type(content) == 'table' and content or vim.split(content, '\n', { plain = true })
    vim.fn.writefile(lines, path)
  end
  return dir
end

local function open_buffer(path, lines, filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, path)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = filetype or ''
  return buf
end

local function make_request(buf, line, character)
  local uri = vim.uri_from_fname(vim.api.nvim_buf_get_name(buf))
  return {
    textDocument = { uri = uri },
    position = { line = line or 0, character = character or 0 },
  }
end

local function run(fn, params, ctx)
  local done, result, err = false, nil, nil
  fn(params, ctx, function(e, r)
    err = e
    result = r
    done = true
  end)
  vim.wait(5000, function()
    return done
  end, 10)
  expect.equality(done, true)
  return result, err
end

local function uri_of(path)
  return vim.uri_from_fname(path)
end

local function loc(path, start_line, start_char, end_line, end_char)
  return {
    uri = uri_of(path),
    range = {
      start = { line = start_line, character = start_char },
      ['end'] = { line = end_line or start_line, character = end_char },
    },
  }
end

T['definition finds definitions for current language'] = function()
  local dir = make_workspace({
    ['a.py'] = { 'test = 1', 'other = 2' },
    ['b.py'] = { 'def test():', '    pass' },
    ['c.txt'] = { 'test = 1' },
    ['tmp.tmp'] = { 'test = 1' },
  })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1', 'other = 2' }, 'python')
  local ctx = { roots = { dir }, settings = {}, cwd = dir }

  local result, err = run(search.definition, make_request(buf, 0, 1), ctx)
  expect.equality(err, nil)
  expect.equality(result, {
    loc(dir .. '/a.py', 0, 0, 0, 4),
    loc(dir .. '/b.py', 0, 4, 0, 8),
  })
end

T['definition filters definitions inside comments'] = function()
  local dir = make_workspace({
    ['a.js'] = { '// test = 1', 'test = 2' },
  })
  local buf = open_buffer(dir .. '/a.js', { '// test = 1', 'test = 2' }, 'javascript')
  local ctx = { roots = { dir }, settings = {}, cwd = dir }

  local result, err = run(search.definition, make_request(buf, 0, 4), ctx)
  expect.equality(err, nil)
  expect.equality(result, {
    loc(dir .. '/a.js', 1, 0, 1, 4),
  })
end

T['definition returns empty for unsupported language, missing keyword and missing position'] = function()
  local dir = make_workspace({
    ['a.unknown'] = { 'test = 1' },
    ['b.py'] = { 'test = 1' },
  })
  local unknown_buf = open_buffer(dir .. '/a.unknown', { 'test = 1' }, '')
  local python_buf = open_buffer(dir .. '/b.py', { 'test = 1', '   ' }, 'python')
  local ctx = { roots = { dir }, settings = {}, cwd = dir }

  local result, err = run(search.definition, make_request(unknown_buf, 0, 1), ctx)
  expect.equality(err, nil)
  expect.equality(result, {})

  result, err = run(search.definition, make_request(python_buf, 1, 1), ctx)
  expect.equality(err, nil)
  expect.equality(result, {})

  result, err = run(search.definition, {
    textDocument = { uri = 'file:///no/such/doc.py' },
    position = { line = 0, character = 0 },
  }, ctx)
  expect.equality(err, nil)
  expect.equality(result, {})
end

T['definition and references respect rg_prefix'] = function()
  local dir = make_workspace({
    ['.hidden.py'] = { 'test = 1' },
  })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')
  local ctx = { roots = { dir }, settings = {}, cwd = dir }

  local result, err = run(search.definition, make_request(buf, 0, 1), ctx)
  expect.equality(err, nil)
  expect.equality(result, {})

  ctx.settings = { rg_prefix = { '--hidden' } }
  result, err = run(search.definition, make_request(buf, 0, 1), ctx)
  expect.equality(err, nil)
  expect.equality(result, {
    loc(dir .. '/.hidden.py', 0, 0, 0, 4),
  })
end

T['definition returns LSP error when rg exits with 2'] = function()
  local dir = make_workspace({ ['a.py'] = { 'test = 1' } })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')
  local ctx = {
    roots = { dir },
    settings = { rg_append = { '--pcre2', '--bad-regexp-flag-xyz' } },
    cwd = dir,
  }
  local result, err = run(search.definition, make_request(buf, 0, 1), ctx)
  expect.equality(result, nil)
  expect.equality(type(err), 'table')
  expect.equality(err.code, -32603)
  expect.equality(type(err.message), 'string')
end

T['references finds word-boundary usages across filetypes and excludes comments'] = function()
  local dir = make_workspace({
    ['.gitignore'] = { 'ignored.py' },
    ['a.py'] = { 'test = 1', '# test comment', 'mytest = 2' },
    ['b.txt'] = { 'test and test' },
    ['ignored.py'] = { 'test = 3' },
    ['tmp.tmp'] = { 'test = 4' },
  })
  vim.fn.mkdir(dir .. '/.git', 'p')
  local buf = open_buffer(dir .. '/a.py', { 'test = 1', '# test comment', 'mytest = 2' }, 'python')
  local ctx = { roots = { dir }, settings = {}, cwd = dir }

  local result, err = run(search.references, make_request(buf, 0, 1), ctx)
  expect.equality(err, nil)
  expect.equality(result, {
    loc(dir .. '/a.py', 0, 0, 0, 4),
    loc(dir .. '/b.txt', 0, 0, 0, 4),
    loc(dir .. '/b.txt', 0, 9, 0, 13),
  })
end

T['references includeDeclaration=false removes declarations'] = function()
  local dir = make_workspace({
    ['a.py'] = { 'test = 1', 'print(test)' },
  })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1', 'print(test)' }, 'python')
  local ctx = { roots = { dir }, settings = {}, cwd = dir }

  local params = make_request(buf, 0, 1)
  params.context = { includeDeclaration = true }
  local with_decl, err = run(search.references, params, ctx)
  expect.equality(err, nil)
  expect.equality(with_decl, {
    loc(dir .. '/a.py', 0, 0, 0, 4),
    loc(dir .. '/a.py', 1, 6, 1, 10),
  })

  params.context = { includeDeclaration = false }
  local without_decl, err2 = run(search.references, params, ctx)
  expect.equality(err2, nil)
  expect.equality(without_decl, {
    loc(dir .. '/a.py', 1, 6, 1, 10),
  })
end

T['references work for filetypes without language rules'] = function()
  local dir = make_workspace({
    ['notes.txt'] = { 'test once', 'test twice' },
  })
  local buf = open_buffer(dir .. '/notes.txt', { 'test once', 'test twice' }, 'text')
  local ctx = { roots = { dir }, settings = {}, cwd = dir }

  local result, err = run(search.references, make_request(buf, 0, 1), ctx)
  expect.equality(err, nil)
  expect.equality(result, {
    loc(dir .. '/notes.txt', 0, 0, 0, 4),
    loc(dir .. '/notes.txt', 1, 0, 1, 4),
  })
end

T['references respect rg_append'] = function()
  local dir = make_workspace({
    ['.gitignore'] = { 'ignored.py' },
    ['a.py'] = { 'test = 1' },
    ['ignored.py'] = { 'test = 3' },
  })
  vim.fn.mkdir(dir .. '/.git', 'p')
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')
  local ctx = { roots = { dir }, settings = { rg_append = { '--no-ignore' } }, cwd = dir }

  local result, err = run(search.references, make_request(buf, 0, 1), ctx)
  expect.equality(err, nil)
  expect.equality(result, {
    loc(dir .. '/a.py', 0, 0, 0, 4),
    loc(dir .. '/ignored.py', 0, 0, 0, 4),
  })
end

T['references handle multiple workspace roots'] = function()
  local dir1 = make_workspace({ ['a.py'] = { 'test = 1' } })
  local dir2 = make_workspace({ ['b.py'] = { 'test = 2' } })
  local buf = open_buffer(dir1 .. '/a.py', { 'test = 1' }, 'python')
  local ctx = { roots = { dir1, dir2 }, settings = {}, cwd = dir1 }

  local result, err = run(search.references, make_request(buf, 0, 1), ctx)
  expect.equality(err, nil)
  expect.equality(result, {
    loc(dir1 .. '/a.py', 0, 0, 0, 4),
    loc(dir2 .. '/b.py', 0, 0, 0, 4),
  })
end

return T
