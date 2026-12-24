-- In-process LSP RPC server for dumb_ls.
local search = require('dumb_ls.search')

local M = {}

local SERVER_NAME = 'dumb_ls'
local SERVER_VERSION = '0.1.0'
local REQUEST_CANCELLED = -32800
local INTERNAL_ERROR = -32603

-- Always deliver responses on the main loop: in-process callbacks triggered from
-- vim.system/libuv run in a fast event context where most Neovim APIs are forbidden.
local function deliver(callback, err, result)
  vim.schedule(function()
    callback(err, result)
  end)
end

local function uri_to_fname(uri)
  if vim.uri and vim.uri.to_fname then
    return vim.uri.to_fname(uri)
  end
  return vim.uri_to_fname(uri)
end

local function roots_from_initialize(params, config)
  local roots = {}
  if type(params) == 'table' and type(params.workspaceFolders) == 'table' then
    for _, folder in ipairs(params.workspaceFolders) do
      if type(folder) == 'table' and type(folder.uri) == 'string' and folder.uri ~= '' then
        roots[#roots + 1] = uri_to_fname(folder.uri)
      end
    end
  end
  if #roots == 0 and type(params) == 'table' and type(params.rootUri) == 'string' and params.rootUri ~= '' then
    roots[1] = uri_to_fname(params.rootUri)
  elseif #roots == 0 and type(params) == 'table' and type(params.rootPath) == 'string' and params.rootPath ~= '' then
    roots[1] = params.rootPath
  end
  if #roots == 0 and config and type(config.root_dir) == 'string' and config.root_dir ~= '' then
    roots[1] = config.root_dir
  end
  if #roots == 0 then
    roots[1] = vim.fn.getcwd()
  end
  return roots
end

--- Create an in-process LSP client implementation.
---@param dispatchers table?
---@param config table?
---@return table
function M.create(dispatchers, config)
  local closing = false
  local next_request_id = 0
  local active_requests = {}
  local state = {
    roots = {},
    settings = search.normalize_settings(config and config.settings),
    config = config or {},
  }

  local function notify_exit(code, signal)
    if dispatchers and type(dispatchers.on_exit) == 'function' then
      dispatchers.on_exit(code, signal)
    end
  end

  local function kill_all()
    for id, entry in pairs(active_requests) do
      active_requests[id] = nil
      if not entry.done then
        entry.done = true
        if entry.ctrl then
          pcall(entry.ctrl.kill, entry.ctrl)
        end
        deliver(entry.callback, { code = REQUEST_CANCELLED, message = 'Request cancelled' }, nil)
      end
    end
  end

  local function finish_entry(entry, err, result)
    if entry.done then
      return
    end
    entry.done = true
    if active_requests[entry.id] == entry then
      active_requests[entry.id] = nil
    end
    deliver(entry.callback, err, result)
  end

  local function cancel_request(id)
    local entry = active_requests[id]
    if not entry or entry.done then
      return
    end
    entry.done = true
    active_requests[id] = nil
    if entry.ctrl then
      pcall(entry.ctrl.kill, entry.ctrl)
    end
    deliver(entry.callback, { code = REQUEST_CANCELLED, message = 'Request cancelled' }, nil)
  end

  local function handle_search(method, params, callback, request_id)
    local entry = {
      id = request_id,
      done = false,
      callback = callback,
    }
    active_requests[request_id] = entry

    local ctx = {
      roots = state.roots,
      cwd = state.roots[1],
      settings = state.settings,
    }
    local handler = method == 'textDocument/references' and search.references or search.definition
    local ok, ctrl = pcall(handler, params, ctx, function(err, result)
      finish_entry(entry, err, result)
    end)
    if not ok then
      finish_entry(entry, { code = INTERNAL_ERROR, message = 'dumb_ls: ' .. tostring(ctrl) }, nil)
      return
    end
    if entry.done then
      if ctrl then
        pcall(ctrl.kill, ctrl)
      end
    else
      entry.ctrl = ctrl
    end
  end

  local function respond(method, params, callback, request_id)
    if method == 'initialize' then
      state.roots = roots_from_initialize(params, state.config)
      deliver(callback, nil, {
        capabilities = {
          textDocumentSync = vim.lsp.protocol.TextDocumentSyncKind.None,
          definitionProvider = true,
          referencesProvider = true,
        },
        serverInfo = {
          name = SERVER_NAME,
          version = SERVER_VERSION,
        },
      })
      return
    end

    if method == 'shutdown' then
      closing = true
      kill_all()
      deliver(callback, nil, nil)
      return
    end

    if method == 'textDocument/definition' or method == 'textDocument/references' then
      handle_search(method, params, callback, request_id)
      return
    end

    if method == '$/cancelRequest' then
      cancel_request(params and params.id)
      deliver(callback, nil, nil)
      return
    end

    deliver(callback, nil, nil)
  end

  return {
    request = function(method, params, callback)
      next_request_id = next_request_id + 1
      respond(method, params, callback or function() end, next_request_id)
      return true, next_request_id
    end,
    notify = function(method, params)
      if method == 'workspace/didChangeConfiguration' then
        if type(params) == 'table' then
          state.settings = search.normalize_settings(params.settings or params)
        end
        return
      end
      if method == '$/cancelRequest' then
        cancel_request(params and params.id)
        return
      end
      if method == 'exit' then
        closing = true
        kill_all()
        notify_exit(0, 0)
      end
    end,
    is_closing = function()
      return closing
    end,
    terminate = function()
      closing = true
      kill_all()
      notify_exit(0, 15)
    end,
  }
end

return M
