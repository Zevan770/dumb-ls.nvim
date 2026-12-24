local MiniTest = require('mini.test')
local expect = MiniTest.expect

local gen = require('dumb_ls._generate')

local fixture_path = 'tests/fixtures/dumb-jump-mini.el'
local fixture_text = table.concat(vim.fn.readfile(fixture_path), '\n') .. '\n'

local T = MiniTest.new_set()

T['parse_sexp handles comments, quotes, escapes and nesting'] = function()
  local text = "(defcustom x '(a ; comment\n  \"hello \\\"world\\\"\\n\" \"a\\sb\" (nested (1 2)) :key val))"
  local value = gen.parse_sexp(text)
  expect.equality(value, {
    'defcustom',
    'x',
    { 'a', 'hello "world"\n', 'a b', { 'nested', { '1', '2' } }, ':key', 'val' },
  })
end

T['extract keeps only rg rules and transforms placeholders'] = function()
  local data = gen.extract(fixture_text)

  local rule_langs = vim.tbl_keys(data.rules)
  table.sort(rule_langs)
  expect.equality(rule_langs, { 'cpp', 'python' })
  expect.equality(data.rules.cpp, {
    {
      type = 'function',
      regex = '\\bJJJ\\s*\\(',
      tests = { 'int test(', 'void test (' },
      not_ = { 'int testX(', 'int other(' },
    },
  })
  expect.equality(data.rules.python, {
    {
      type = 'variable',
      regex = '^\\s*JJJ\\s*=.*($|[^a-zA-Z0-9?*-])',
      tests = { 'test = 1' },
      not_ = { 'test == 1' },
    },
  })
end

T['extract builds language metadata'] = function()
  local data = gen.extract(fixture_text)

  expect.equality(data.languages.cpp, {
    rg_types = { 'c', 'cpp' },
    exts = {},
    comments = { '//', '/*' },
  })
  expect.equality(data.languages.python, {
    rg_types = { 'py' },
    exts = {},
    comments = { '#' },
  })
  expect.equality(data.languages.shell, {
    rg_types = {},
    exts = { 'sh' },
    comments = { '#' },
  })
  expect.equality(data.extensions, {
    cpp = 'cpp',
    h = 'cpp',
    py = 'python',
    sh = 'shell',
  })
  expect.equality(data.aliases.sh, 'shell')
  expect.equality(data.aliases.arduino, 'cpp')
  expect.equality(data.aliases.c, 'cpp')
  expect.equality(data.aliases.javascriptreact, 'javascript')
  expect.equality(data.aliases.typescriptreact, 'typescript')
end

T['extract omits ambiguous extensions'] = function()
  local text = [[
(defcustom dumb-jump-language-file-exts
  '((:language "alpha" :ext "x" :agtype nil :rgtype nil)
    (:language "beta" :ext "x" :agtype nil :rgtype nil))
  "doc")
]]
  local data = gen.extract(text)
  expect.equality(data.extensions.x, nil)
  expect.equality(data.languages.alpha.exts, { 'x' })
  expect.equality(data.languages.beta.exts, { 'x' })
end

T['render produces loadable deterministic Lua'] = function()
  local data = gen.extract(fixture_text)
  data.source = { url = 'https://example.test/dumb-jump.el', sha256 = 'abc123' }

  local first = gen.render(data)
  local second = gen.render(data)
  expect.equality(first, second)
  expect.equality(first:find('dumb-jump.el', 1, true) ~= nil, true)

  local chunk = assert(load(first))
  local loaded = chunk()
  expect.equality(loaded.source, data.source)
  expect.equality(loaded.rules.cpp, data.rules.cpp)
  expect.equality(loaded.languages, data.languages)
  expect.equality(loaded.extensions, data.extensions)
  expect.equality(loaded.aliases, data.aliases)
end

T['CLI writes generated file and --check detects staleness'] = function()
  local out = vim.fn.tempname() .. '.lua'
  local script = vim.fn.fnamemodify('scripts/update-lang-map.lua', ':p')
  local function run(args)
    return vim.system({ vim.v.progpath, '-l', script, unpack(args) }, { text = true }):wait()
  end

  local write = run({ '--file', fixture_path, '--out', out })
  expect.equality(write.code, 0)
  expect.equality(vim.fn.filereadable(out), 1)

  local check_ok = run({ '--file', fixture_path, '--out', out, '--check' })
  expect.equality(check_ok.code, 0)

  vim.fn.writefile({ '-- tampered' }, out)
  local check_bad = run({ '--file', fixture_path, '--out', out, '--check' })
  expect.equality(check_bad.code ~= 0, true)

  os.remove(out)
end

return T
