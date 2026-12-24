local MiniTest = require('mini.test')
local expect = MiniTest.expect

local rules = require('dumb_ls.rules')

local T = MiniTest.new_set()

T['get_language prefers unique filename extensions'] = function()
  expect.equality(rules.get_language({ path = '/tmp/foo.py', language_id = 'c' }), 'python')
  expect.equality(rules.get_language({ path = '/tmp/foo.h', language_id = 'c' }), 'cpp')
  expect.equality(rules.get_language({ path = '/tmp/foo.c', language_id = 'c' }), 'cpp')
  expect.equality(rules.get_language({ path = '/tmp/foo.el.gz', language_id = 'text' }), 'elisp')
end

T['get_language falls back to language_id aliases'] = function()
  expect.equality(rules.get_language({ path = '/tmp/foo.unknown', language_id = 'javascriptreact' }), 'javascript')
  expect.equality(rules.get_language({ path = '/tmp/foo.unknown', language_id = 'typescriptreact' }), 'typescript')
  expect.equality(rules.get_language({ path = '/tmp/foo.unknown', language_id = 'cpp' }), 'cpp')
  expect.equality(rules.get_language({ path = '/tmp/foo.unknown', language_id = 'no-such-lang' }), nil)
  expect.equality(rules.get_language({ path = '/tmp/foo', language_id = '' }), nil)
end

T['get_rules returns generated rules per language'] = function()
  local cpp = rules.get_rules('cpp')
  expect.equality(type(cpp), 'table')
  expect.equality(#cpp > 0, true)
  expect.equality(cpp[1].regex:find('JJJ', 1, true) ~= nil, true)
  expect.equality(rules.get_rules('no-such-lang'), nil)
end

T['get_comments returns comment prefixes'] = function()
  local python = rules.get_comments('python')
  expect.equality(python, { '#' })
  local cpp = rules.get_comments('cpp')
  local joined = table.concat(cpp, ',')
  expect.equality(joined:find('//', 1, true) ~= nil, true)
  expect.equality(joined:find('/*', 1, true) ~= nil, true)
  expect.equality(rules.get_comments('no-such-lang'), {})
end

T['get_rg_filter uses rg types when available else extension globs'] = function()
  expect.equality(rules.get_rg_filter('cpp'), { '-t', 'c', '-t', 'cpp' })
  expect.equality(rules.get_rg_filter('python'), { '-t', 'py' })
  expect.equality(rules.get_rg_filter('shell'), {
    '-g',
    '*.bash',
    '-g',
    '*.csh',
    '-g',
    '*.ksh',
    '-g',
    '*.sh',
    '-g',
    '*.tcsh',
  })
  expect.equality(rules.get_rg_filter('no-such-lang'), {})
end

T['escape quotes PCRE metacharacters'] = function()
  expect.equality(rules.escape('foo'), 'foo')
  expect.equality(rules.escape('名字'), '名字')
  expect.equality(
    rules.escape('a.b*c$d(e)[f]{g}|h+i?j-k\\l'),
    'a\\.b\\*c\\$d\\(e\\)\\[f\\]\\{g\\}\\|h\\+i\\?j\\-k\\\\l'
  )
  expect.equality(rules.escape('a b'), 'a b')
end

T['populate replaces every JJJ with escaped keyword'] = function()
  expect.equality(
    rules.populate('^\\s*JJJ\\s*=.*($|[^a-zA-Z0-9?*-])', 'foo.bar'),
    '^\\s*foo\\.bar\\s*=.*($|[^a-zA-Z0-9?*-])'
  )
  expect.equality(rules.populate('JJJ + JJJ', 'a+b'), 'a\\+b + a\\+b')
  expect.equality(rules.populate('\\bJJJ\\s*\\(', 'test'), '\\btest\\s*\\(')
end

return T
