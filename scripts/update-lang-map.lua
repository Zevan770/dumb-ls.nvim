-- Regenerate lua/dumb_ls/lang_map.lua from dumb-jump.el.
-- Usage: nvim -l scripts/update-lang-map.lua [--file PATH] [--url URL] [--out PATH] [--check]
local DEFAULT_URL = 'https://raw.githubusercontent.com/jacktasia/dumb-jump/master/dumb-jump.el'

local script_path = debug.getinfo(1, 'S').source:sub(2)
local root = vim.fn.fnamemodify(script_path, ':p:h:h')
package.path = root .. '/lua/?.lua;' .. package.path

local gen = require('dumb_ls._generate')

local function fail(message)
  io.stderr:write(message .. '\n')
  io.stderr:flush()
  vim.cmd('cquit 1')
end

local function parse_args(argv)
  local opts = {
    url = DEFAULT_URL,
    out = root .. '/lua/dumb_ls/lang_map.lua',
    check = false,
  }
  local i = 1
  while i <= #argv do
    local arg = argv[i]
    if arg == '--file' then
      opts.file = argv[i + 1]
      i = i + 1
    elseif arg == '--url' then
      opts.url = argv[i + 1]
      i = i + 1
    elseif arg == '--out' then
      opts.out = argv[i + 1]
      i = i + 1
    elseif arg == '--check' then
      opts.check = true
    else
      fail('unknown argument: ' .. tostring(arg))
    end
    i = i + 1
  end
  return opts
end

local function read_file(path)
  local fd, err = io.open(path, 'rb')
  if not fd then
    fail('cannot read ' .. path .. ': ' .. tostring(err))
  end
  local text = fd:read('*a')
  fd:close()
  return text
end

local function fetch(url)
  if vim.fn.executable('curl') == 0 then
    fail('curl is required to download dumb-jump.el')
  end
  local result = vim.system({ 'curl', '-fsSL', url }, { text = true }):wait()
  if result.code ~= 0 then
    fail('failed to download ' .. url .. ': ' .. tostring(result.stderr))
  end
  return result.stdout
end

local opts = parse_args(_G.arg or {})
local text, source_url
if opts.file then
  text = read_file(opts.file)
  source_url = 'file://' .. vim.fn.fnamemodify(opts.file, ':p')
else
  text = fetch(opts.url)
  source_url = opts.url
end

local data = gen.build(text, source_url)
local rendered = gen.render(data)

if opts.check then
  local current = read_file(opts.out)
  if current ~= rendered then
    io.stderr:write('lang_map.lua is stale; run scripts/update-lang-map.lua\n')
    io.stderr:flush()
    vim.cmd('cquit 1')
  end
  print('lang_map.lua is up to date')
else
  local dir = vim.fn.fnamemodify(opts.out, ':h')
  vim.fn.mkdir(dir, 'p')
  local fd, err = io.open(opts.out, 'wb')
  if not fd then
    fail('cannot write ' .. opts.out .. ': ' .. tostring(err))
  end
  fd:write(rendered)
  fd:close()
  print('wrote ' .. opts.out)
end
