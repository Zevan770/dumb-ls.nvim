local MiniTest = require('mini.test')
local expect = MiniTest.expect

local server = require('dumb_ls.server')

local T = MiniTest.new_set({
  hooks = {
    post_case = function()
      for _, dir in ipairs(_G.__dumb_ls_server_dirs or {}) do
        vim.fn.delete(dir, 'rf')
      end
      _G.__dumb_ls_server_dirs = {}
    end,
  },
})

local function make_workspace(files)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  _G.__dumb_ls_server_dirs = _G.__dumb_ls_server_dirs or {}
  _G.__dumb_ls_server_dirs[#_G.__dumb_ls_server_dirs + 1] = dir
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
  return {
    textDocument = { uri = vim.uri.from_fname(vim.api.nvim_buf_get_name(buf)) },
    position = { line = line or 0, character = character or 0 },
  }
end

local function loc(path, start_line, start_char, end_line, end_char)
  return {
    uri = vim.uri.from_fname(path),
    range = {
      start = { line = start_line, character = start_char },
      ['end'] = { line = end_line or start_line, character = end_char },
    },
  }
end

local function new_direct(config)
  local exits = {}
  local instance = server.create({
    on_exit = function(code, signal)
      exits[#exits + 1] = { code = code, signal = signal }
    end,
  }, config or {})
  return instance, exits
end

local function request(instance, method, params)
  local done, result, err = false, nil, nil
  local ok, request_id = instance.request(method, params, function(e, r)
    err = e
    result = r
    done = true
  end)
  expect.equality(ok, true)
  return function(timeout)
    vim.wait(timeout or 5000, function()
      return done
    end, 10)
    expect.equality(done, true)
    return result, err, request_id
  end
end

T['initialize reports capabilities and serves definition requests'] = function()
  local dir = make_workspace({
    ['a.py'] = { 'test = 1' },
    ['b.py'] = { 'def test():', '    pass' },
  })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')
  local instance = new_direct({})

  local wait = request(instance, 'initialize', {
    workspaceFolders = { { uri = vim.uri.from_fname(dir), name = 'ws' } },
  })
  local result, err = wait()
  expect.equality(err, nil)
  expect.equality(result.capabilities.definitionProvider, true)
  expect.equality(result.capabilities.referencesProvider, true)
  expect.equality(result.capabilities.textDocumentSync, 0)
  expect.equality(result.serverInfo.name, 'dumb_ls')

  local wait_def = request(instance, 'textDocument/definition', make_request(buf, 0, 1))
  local defs, def_err = wait_def()
  expect.equality(def_err, nil)
  expect.equality(defs, {
    loc(dir .. '/a.py', 0, 0, 0, 4),
    loc(dir .. '/b.py', 0, 4, 0, 8),
  })

  local params = make_request(buf, 0, 1)
  params.context = { includeDeclaration = false }
  local wait_refs = request(instance, 'textDocument/references', params)
  local refs, refs_err = wait_refs()
  expect.equality(refs_err, nil)
  expect.equality(refs, {})
end

T['initialize falls back to config.root_dir and didChangeConfiguration updates settings'] = function()
  local dir = make_workspace({
    ['.hidden.py'] = { 'test = 1' },
  })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')
  local instance = new_direct({ root_dir = dir, settings = {} })
  local wait_init = request(instance, 'initialize', {})
  local init_result = wait_init()
  expect.equality(init_result.serverInfo.name, 'dumb_ls')

  local wait_empty = request(instance, 'textDocument/definition', make_request(buf, 0, 1))
  local empty_result, empty_err = wait_empty()
  expect.equality(empty_err, nil)
  expect.equality(empty_result, {})

  instance.notify('workspace/didChangeConfiguration', {
    settings = { rg_prefix = { '--hidden' } },
  })
  local wait_hidden = request(instance, 'textDocument/definition', make_request(buf, 0, 1))
  local hidden_result, hidden_err = wait_hidden()
  expect.equality(hidden_err, nil)
  expect.equality(hidden_result, {
    loc(dir .. '/.hidden.py', 0, 0, 0, 4),
  })
end

T['unknown requests return nil and shutdown/exit clean up'] = function()
  local dir = make_workspace({ ['a.py'] = { 'test = 1' } })
  local instance, exits = new_direct({ root_dir = dir })
  local wait_init = request(instance, 'initialize', {})
  wait_init()

  local wait_unknown = request(instance, 'workspace/symbol', { query = 'test' })
  local unknown_result, unknown_err = wait_unknown()
  expect.equality(unknown_err, nil)
  expect.equality(unknown_result, nil)

  local wait_shutdown = request(instance, 'shutdown', nil)
  local shutdown_result, shutdown_err = wait_shutdown()
  expect.equality(shutdown_err, nil)
  expect.equality(shutdown_result, nil)

  instance.notify('exit', nil)
  expect.equality(#exits, 1)
  expect.equality(exits[1].code, 0)
  expect.equality(instance.is_closing(), true)
end

T['cancelling an active request responds with RequestCancelled'] = function()
  local dir = make_workspace({
    ['a.py'] = { 'test = 1' },
    ['big.py'] = {},
  })
  local lines = {}
  for i = 1, 500 do
    lines[#lines + 1] = 'test = ' .. i
  end
  vim.fn.writefile(lines, dir .. '/big.py')
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')
  local instance = new_direct({ root_dir = dir })
  request(instance, 'initialize', {})()

  local done, result, err = false, nil, nil
  local _, request_id = instance.request('textDocument/definition', make_request(buf, 0, 1), function(e, r)
    err = e
    result = r
    done = true
  end)
  instance.notify('$/cancelRequest', { id = request_id })
  vim.wait(2000, function()
    return done
  end, 10)
  expect.equality(done, true)
  expect.equality(result, nil)
  expect.equality(type(err), 'table')
  expect.equality(err.code, -32800)
end

T['responses are deferred to the main loop even for synchronous short-circuits'] = function()
  local dir = make_workspace({ ['a.py'] = { 'test = 1', '   ' } })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1', '   ' }, 'python')
  local instance = new_direct({ root_dir = dir })
  request(instance, 'initialize', {})()

  local done, result, err = false, nil, nil
  instance.request('textDocument/definition', make_request(buf, 1, 1), function(e, r)
    err, result = e, r
    done = true
  end)
  expect.equality(done, false)
  vim.wait(1000, function()
    return done
  end, 10)
  expect.equality(done, true)
  expect.equality(err, nil)
  expect.equality(result, {})
end

T['async responses are delivered outside fast event context'] = function()
  local dir = make_workspace({ ['a.py'] = { 'test = 1' } })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')
  local instance = new_direct({ root_dir = dir })
  request(instance, 'initialize', {})()

  local done, in_fast = false, nil
  instance.request('textDocument/definition', make_request(buf, 0, 1), function()
    in_fast = vim.in_fast_event()
    done = true
  end)
  vim.wait(5000, function()
    return done
  end, 10)
  expect.equality(done, true)
  expect.equality(in_fast, false)
end

T['real client handlers can call locations_to_items after async response'] = function()
  local dir = make_workspace({
    ['a.py'] = { 'test = 1' },
    ['b.py'] = { 'def test():', '    pass' },
  })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')
  local config = vim.lsp.config['dumb_ls']
  local client_id = vim.lsp.start({
    name = 'dumb_ls_fast_event_test',
    cmd = config.cmd,
    root_dir = dir,
    settings = {},
  })
  local client = vim.lsp.get_client_by_id(client_id)
  expect.equality(vim.wait(3000, function()
    return client ~= nil and client.initialized == true
  end, 10), true)
  vim.lsp.buf_attach_client(buf, client_id)

  local done, util_ok, util_result, util_err = false, nil, nil, nil
  local ok = client:request('textDocument/definition', make_request(buf, 0, 1), function(err, result)
    util_ok, util_result = pcall(vim.lsp.util.locations_to_items, result, 'utf-16')
    util_err = err
    done = true
  end, buf)
  expect.equality(ok, true)
  vim.wait(5000, function()
    return done
  end, 10)
  expect.equality(done, true)
  expect.equality(util_err, nil)
  expect.equality(util_ok, true)
  expect.equality(#util_result, 2)

  client:stop(true)
  vim.wait(1000, function()
    local c = vim.lsp.get_client_by_id(client_id)
    return c == nil or c:is_stopped()
  end, 10)
end

T['missing rg returns an LSP error'] = function()
  local dir = make_workspace({ ['a.py'] = { 'test = 1' } })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')
  local instance = new_direct({ root_dir = dir })
  request(instance, 'initialize', {})()

  local old_path = vim.env.PATH
  vim.env.PATH = '/nonexistent-dumb-ls-path'
  local wait = request(instance, 'textDocument/definition', make_request(buf, 0, 1))
  local result, err = wait()
  vim.env.PATH = old_path

  expect.equality(result, nil)
  expect.equality(type(err), 'table')
  expect.equality(err.code, -32603)
  expect.equality(type(err.message), 'string')
end

T['lsp config is discovered and works through a real in-process client'] = function()
  local dir = make_workspace({
    ['a.py'] = { 'test = 1' },
    ['b.py'] = { 'def test():', '    pass' },
  })
  local buf = open_buffer(dir .. '/a.py', { 'test = 1' }, 'python')

  local config = vim.lsp.config['dumb_ls']
  expect.equality(type(config), 'table')
  expect.equality(type(config.cmd), 'function')

  local client_id = vim.lsp.start({
    name = 'dumb_ls_test',
    cmd = config.cmd,
    root_dir = dir,
    settings = {},
  })
  expect.equality(type(client_id), 'number')
  local client = vim.lsp.get_client_by_id(client_id)
  expect.equality(vim.wait(3000, function()
    return client ~= nil and client.initialized == true
  end, 10), true)
  expect.equality(vim.lsp.buf_attach_client(buf, client_id), true)

  local response = client:request_sync('textDocument/definition', make_request(buf, 0, 1), 5000, buf)
  expect.equality(type(response), 'table')
  expect.equality(response.err, nil)
  expect.equality(response.result, {
    loc(dir .. '/a.py', 0, 0, 0, 4),
    loc(dir .. '/b.py', 0, 4, 0, 8),
  })

  client:stop(true)
  vim.wait(1000, function()
    return vim.lsp.get_client_by_id(client_id) == nil or vim.lsp.get_client_by_id(client_id):is_stopped()
  end, 10)
end

return T
