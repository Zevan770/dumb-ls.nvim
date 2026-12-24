local MiniTest = require('mini.test')
local expect = MiniTest.expect

local positions = require('dumb_ls.positions')

local T = MiniTest.new_set()

T['offset_to_position maps multiline match offsets to keyword line'] = function()
  local lines = 'first test\nsecond line\n'
  local start = positions.offset_to_position(lines, 1, 11)
  expect.equality(start, { line = 1, character = 0, line_text = 'second line' })

  local first = positions.offset_to_position(lines, 1, 6)
  expect.equality(first, { line = 0, character = 6, line_text = 'first test' })
end

T['offset_to_position converts byte columns to UTF-16'] = function()
  local lines = 'a😀b\nnext'
  local pos = positions.offset_to_position(lines, 3, 5)
  expect.equality(pos, { line = 2, character = 3, line_text = 'a😀b' })
end

T['range_from_offset returns LSP range'] = function()
  local range = positions.range_from_offset('first test\nsecond line\n', 1, 6, 10)
  expect.equality(range, {
    start = { line = 0, character = 6 },
    ['end'] = { line = 0, character = 10 },
  })

  local range2 = positions.range_from_offset('a😀b\n', 7, 1, 5)
  expect.equality(range2, {
    start = { line = 6, character = 1 },
    ['end'] = { line = 6, character = 3 },
  })
end

return T
