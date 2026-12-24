local MiniTest = require('mini.test')
local expect = MiniTest.expect

local rg = require('dumb_ls.rg')

local T = MiniTest.new_set()

local function run_search(opts)
  local done, result, err = false, nil, nil
  local proc = rg.search(opts, function(e, matches)
    err = e
    result = matches
    done = true
  end)
  vim.wait(5000, function()
    return done
  end, 10)
  expect.equality(done, true)
  return result, err, proc
end

T['search parses JSON matches and submatches'] = function()
  local result, err = run_search({
    args = { 'rg', '--json', '--color', 'never', '--no-heading', '--line-number', '-F', '-w', '--', 'foo' },
    text = 'foo bar foo\nnope\n',
  })
  expect.equality(err, nil)
  expect.equality(#result, 1)
  expect.equality(result[1].line, 1)
  expect.equality(result[1].lines, 'foo bar foo\n')
  expect.equality(#result[1].submatches, 2)
  expect.equality(result[1].submatches[1].start, 0)
  expect.equality(result[1].submatches[1]['end'], 3)
  expect.equality(result[1].submatches[2].start, 8)
  expect.equality(result[1].submatches[2]['end'], 11)
end

T['search supports multiline matches'] = function()
  local result, err = run_search({
    args = {
      'rg',
      '--json',
      '--color',
      'never',
      '--no-heading',
      '--line-number',
      '-U',
      '--pcre2',
      '-e',
      '^first.*\\n^second',
    },
    text = 'first test\nsecond line\n',
  })
  expect.equality(err, nil)
  expect.equality(#result, 1)
  expect.equality(result[1].line, 1)
  expect.equality(result[1].lines, 'first test\nsecond line\n')
end

T['search returns empty list on no matches'] = function()
  local result, err = run_search({
    args = { 'rg', '--json', '--color', 'never', '--', 'not-there' },
    text = 'foo\n',
  })
  expect.equality(err, nil)
  expect.equality(result, {})
end

T['search reports exit code 2 as error'] = function()
  local result, err = run_search({
    args = { 'rg', '--json', '--pcre2', '-e', 'unclosed(', '--', 'foo' },
    text = 'foo\n',
  })
  expect.equality(result, nil)
  expect.equality(type(err), 'table')
  expect.equality(err.exit_code, 2)
  expect.equality(type(err.message), 'string')
  expect.equality(err.message ~= '', true)
end

T['search reports missing executable as error'] = function()
  local result, err = run_search({
    args = { 'definitely-not-a-real-rg-binary', '--json' },
    text = '',
  })
  expect.equality(result, nil)
  expect.equality(type(err), 'table')
  expect.equality(type(err.message), 'string')
end

return T
