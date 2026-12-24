local MiniTest = require('mini.test')
local expect = MiniTest.expect

local lang_map = require('dumb_ls.lang_map')

local T = MiniTest.new_set()

local function run_rg(pattern, sample)
  return vim.system(
    { 'rg', '--pcre2', '-U', '-q', '--no-messages', '--color', 'never', '-e', pattern },
    { stdin = sample }
  ):wait()
end

for _, lang in ipairs(vim.fn.sort(vim.tbl_keys(lang_map.rules))) do
  T[lang] = function()
    local failures = {}
    for rule_index, rule in ipairs(lang_map.rules[lang]) do
      local pattern = rule.regex:gsub('JJJ', 'test')
      for _, sample in ipairs(rule.tests or {}) do
        local result = run_rg(pattern, sample)
        if result.code ~= 0 then
          failures[#failures + 1] = string.format(
            '%s rule %d should match %q; pattern=%q; rc=%d; stderr=%q',
            lang,
            rule_index,
            sample,
            pattern,
            result.code,
            result.stderr or ''
          )
        end
      end
      for _, sample in ipairs(rule.not_ or {}) do
        local result = run_rg(pattern, sample)
        if result.code ~= 1 then
          failures[#failures + 1] = string.format(
            '%s rule %d should not match %q; pattern=%q; rc=%d; stderr=%q',
            lang,
            rule_index,
            sample,
            pattern,
            result.code,
            result.stderr or ''
          )
        end
      end
    end
    expect.equality(failures, {})
  end
end

return T
