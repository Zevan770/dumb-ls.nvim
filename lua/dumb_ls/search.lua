-- Search helpers for definitions and references.
local positions = require('dumb_ls.positions')
local rg = require('dumb_ls.rg')
local rules = require('dumb_ls.rules')

local M = {}

local function uri_from_fname(path)
  if vim.uri and vim.uri.from_fname then
    return vim.uri.from_fname(path)
  end
  return uri_from_fname(path)
end

local function uri_to_fname(uri)
  if vim.uri and vim.uri.to_fname then
    return vim.uri.to_fname(uri)
  end
  return uri_to_fname(uri)
end

local function uri_to_bufnr(uri)
  if vim.uri and vim.uri.to_buf then
    return vim.uri.to_buf(uri)
  end
  return vim.uri_to_bufnr(uri)
end


local IGNORE_GLOBS = { '-g', '!*.tmp', '-g', '!*.temp' }

local function utf16_to_byte(line, character)
  local ok, byte_index = pcall(vim.str_byteindex, line, character, true)
  if ok and type(byte_index) == 'number' then
    return byte_index
  end
  return character
end

--- Extract the keyword under a UTF-16 LSP cursor position.
---@param bufnr integer
---@param line_nr integer 0-based line index
---@param character integer 0-based UTF-16 column
---@return string|nil
function M.keyword_at(bufnr, line_nr, character)
  if type(bufnr) ~= 'number' or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, line_nr, line_nr + 1, false)
  local line = lines[1]
  if not line or line == '' then
    return nil
  end

  local byte = utf16_to_byte(line, character or 0)
  if byte < 0 then
    byte = 0
  end
  if byte > #line then
    byte = #line
  end

  local ok, keyword = pcall(vim.api.nvim_buf_call, bufnr, function()
    local head = line:sub(1, byte)
    local tail = line:sub(byte + 1)
    if tail == '' then
      return vim.fn.matchstr(head, '\\k*$')
    end
    if vim.fn.matchstr(tail, '^\\k') == '' then
      return ''
    end
    return vim.fn.matchstr(head, '\\k*$') .. vim.fn.matchstr(tail, '^\\k*')
  end)
  if not ok then
    keyword = ''
  end

  if not keyword or keyword == '' then
    if byte >= #line then
      keyword = line:sub(1, byte):match('[%w_]*$') or ''
    else
      local at = line:sub(byte + 1, byte + 1)
      if not at:match('[%w_]') then
        return nil
      end
      local before = line:sub(1, byte):match('[%w_]*$') or ''
      local after = line:sub(byte + 1):match('^[%w_]*') or ''
      keyword = before .. after
    end
  end

  if keyword == '' then
    return nil
  end
  return keyword
end

local function string_list(value)
  local out = {}
  if type(value) == 'table' then
    for _, item in ipairs(value) do
      if type(item) == 'string' then
        out[#out + 1] = item
      end
    end
  end
  return out
end

--- Normalize LSP settings to the two supported argument arrays.
---@param settings table?
---@return { rg_prefix: string[], rg_append: string[] }
function M.normalize_settings(settings)
  settings = type(settings) == 'table' and settings or {}
  return {
    rg_prefix = string_list(settings.rg_prefix),
    rg_append = string_list(settings.rg_append),
  }
end

local function normalize_root(root)
  local path = vim.fs.normalize(vim.fn.fnamemodify(root, ':p'))
  if #path > 1 then
    path = path:gsub('/+$', '')
  end
  return path
end

local function resolve_roots(ctx)
  local roots = {}
  for _, root in ipairs(ctx.roots or {}) do
    if type(root) == 'string' and root ~= '' then
      roots[#roots + 1] = normalize_root(root)
    end
  end
  if #roots == 0 then
    roots[1] = normalize_root(ctx.cwd or vim.fn.getcwd())
  end
  return roots
end

local function resolve_cwd(ctx, roots)
  local cwd = ctx.cwd or roots[1] or vim.fn.getcwd()
  return normalize_root(cwd)
end

local function absolute_path(path, cwd)
  if path:match('^/') or path:match('^%a:[/\\]') then
    return vim.fs.normalize(path)
  end
  return vim.fs.normalize(vim.fs.joinpath(cwd, path))
end

local function resolve_document(params)
  local text_document = params and params.textDocument
  local uri = text_document and text_document.uri
  if type(uri) ~= 'string' or uri == '' then
    return nil
  end
  local ok, bufnr = pcall(uri_to_bufnr, uri)
  if not ok then
    bufnr = nil
  end
  local path = uri_to_fname(uri)
  local language_id = nil
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    language_id = vim.bo[bufnr].filetype
  end
  return { uri = uri, bufnr = bufnr, path = path, language_id = language_id }
end

local function lsp_error(err)
  local message = err and err.message or 'rg failed'
  return { code = -32603, message = 'dumb_ls: ' .. tostring(message) }
end

local function new_controller()
  local ctrl = { procs = {}, killed = false }
  function ctrl:add(proc)
    if not proc then
      return
    end
    if self.killed then
      pcall(proc.kill, proc, 15)
      return
    end
    self.procs[#self.procs + 1] = proc
  end
  function ctrl:kill()
    self.killed = true
    for _, proc in ipairs(self.procs) do
      pcall(proc.kill, proc, 15)
    end
  end
  return ctrl
end

local function excluded_as_comment(path, line_text, fallback_lang)
  local lang = rules.get_language({ path = path }) or fallback_lang
  if not lang then
    return false
  end
  local prefixes = rules.get_comments(lang)
  if #prefixes == 0 then
    return false
  end
  local trimmed = line_text:gsub('^%s+', '')
  for _, prefix in ipairs(prefixes) do
    if prefix ~= '' and trimmed:sub(1, #prefix) == prefix then
      return true
    end
  end
  return false
end

local function item_key(loc)
  local range = loc.range
  return table.concat({
    loc.uri,
    range.start.line,
    range.start.character,
    range['end'].line,
    range['end'].character,
  }, ':')
end

local function sort_items(items, current_path)
  table.sort(items, function(a, b)
    local a_current = a.path == current_path
    local b_current = b.path == current_path
    if a_current ~= b_current then
      return a_current
    end
    if a.path ~= b.path then
      return a.path < b.path
    end
    local a_start = a.loc.range.start
    local b_start = b.loc.range.start
    if a_start.line ~= b_start.line then
      return a_start.line < b_start.line
    end
    return a_start.character < b_start.character
  end)
  local out = {}
  for index, item in ipairs(items) do
    out[index] = item.loc
  end
  return out
end

local function definition_items(matches, keyword, lang, cwd)
  local items = {}
  local seen = {}
  for _, match in ipairs(matches) do
    local lines = match.lines or ''
    local start_byte, len
    local found = lines:find(keyword, 1, true)
    if found then
      start_byte = found - 1
      len = #keyword
    else
      local submatch = match.submatches and match.submatches[1]
      if submatch then
        start_byte = submatch.start or 0
        len = math.max(1, (submatch['end'] or (start_byte + 1)) - start_byte)
      else
        start_byte = 0
        len = math.max(1, math.min(#keyword, #lines))
      end
    end

    local path = absolute_path(match.path, cwd)
    local start_pos = positions.offset_to_position(lines, match.line, start_byte)
    if not excluded_as_comment(path, start_pos.line_text, lang) then
      local range = positions.range_from_offset(lines, match.line, start_byte, start_byte + len)
      local uri = uri_from_fname(path)
      local key = table.concat({
        uri,
        range.start.line,
        range.start.character,
        range['end'].line,
        range['end'].character,
      }, ':')
      if not seen[key] then
        seen[key] = true
        items[#items + 1] = { path = path, loc = { uri = uri, range = range } }
      end
    end
  end
  return items
end

local function reference_items(matches, keyword, lang, cwd)
  local items = {}
  local seen = {}
  for _, match in ipairs(matches) do
    local lines = match.lines or ''
    local path = absolute_path(match.path, cwd)
    local submatches = match.submatches or {}
    if #submatches == 0 then
      local init = 1
      while true do
        local s, e = lines:find(keyword, init, true)
        if not s then
          break
        end
        submatches = vim.list_extend({}, submatches)
        submatches[#submatches + 1] = { start = s - 1, ['end'] = e }
        init = e + 1
      end
    end
    for _, submatch in ipairs(submatches) do
      local start_byte = submatch.start or 0
      local end_byte = submatch['end'] or (start_byte + #keyword)
      local start_pos = positions.offset_to_position(lines, match.line, start_byte)
      if not excluded_as_comment(path, start_pos.line_text, lang) then
        local range = positions.range_from_offset(lines, match.line, start_byte, end_byte)
        local uri = uri_from_fname(path)
        local key = table.concat({
          uri,
          range.start.line,
          range.start.character,
          range['end'].line,
          range['end'].character,
        }, ':')
        if not seen[key] then
          seen[key] = true
          items[#items + 1] = { path = path, loc = { uri = uri, range = range } }
        end
      end
    end
  end
  return items
end

local function base_args(settings, pcre)
  local args = { 'rg' }
  vim.list_extend(args, settings.rg_prefix)
  vim.list_extend(args, { '--json', '--color', 'never', '--no-heading', '--line-number', '-U' })
  if pcre then
    args[#args + 1] = '--pcre2'
  end
  vim.list_extend(args, IGNORE_GLOBS)
  return args
end

local function append_search_tail(args, settings, filter_args, pattern, roots)
  vim.list_extend(args, filter_args or {})
  vim.list_extend(args, settings.rg_append)
  args[#args + 1] = '--'
  args[#args + 1] = pattern
  vim.list_extend(args, roots)
  return args
end

local function run_definition(doc, keyword, lang, ctx, roots, cwd, ctrl, callback)
  local lang_rules = lang and rules.get_rules(lang) or nil
  if not lang_rules or #lang_rules == 0 then
    callback(nil, {})
    return
  end
  local patterns = {}
  for _, rule in ipairs(lang_rules) do
    patterns[#patterns + 1] = '(' .. rules.populate(rule.regex, keyword) .. ')'
  end
  local pattern = table.concat(patterns, '|')
  local args = base_args(ctx.settings, true)
  append_search_tail(args, ctx.settings, rules.get_rg_filter(lang), pattern, roots)
  local proc = rg.search({ args = args, cwd = cwd }, function(err, matches)
    if err then
      callback(lsp_error(err), nil)
      return
    end
    callback(nil, definition_items(matches or {}, keyword, lang, cwd))
  end)
  ctrl:add(proc)
end

--- Handle textDocument/definition.
---@param params table
---@param ctx { roots: string[], cwd?: string, settings?: table }
---@param callback fun(err: table?, result: lsp.Location[]?)
---@return table? controller
function M.definition(params, ctx, callback)
  ctx = vim.tbl_extend('force', { roots = {}, cwd = nil }, ctx or {})
  ctx.settings = M.normalize_settings(ctx.settings)

  local doc = resolve_document(params)
  if not doc then
    callback(nil, {})
    return nil
  end
  local position = params.position or {}
  local keyword = M.keyword_at(doc.bufnr, position.line or 0, position.character or 0)
  if not keyword then
    callback(nil, {})
    return nil
  end

  local lang = rules.get_language(doc)
  if not lang then
    callback(nil, {})
    return nil
  end

  local roots = resolve_roots(ctx)
  local cwd = resolve_cwd(ctx, roots)
  local current_path = absolute_path(doc.path, cwd)
  local ctrl = new_controller()

  run_definition(doc, keyword, lang, ctx, roots, cwd, ctrl, function(err, items)
    if err then
      callback(err, nil)
      return
    end
    callback(nil, sort_items(items, current_path))
  end)
  return ctrl
end

--- Handle textDocument/references.
---@param params table
---@param ctx { roots: string[], cwd?: string, settings?: table }
---@param callback fun(err: table?, result: lsp.Location[]?)
---@return table? controller
function M.references(params, ctx, callback)
  ctx = vim.tbl_extend('force', { roots = {}, cwd = nil }, ctx or {})
  ctx.settings = M.normalize_settings(ctx.settings)

  local doc = resolve_document(params)
  if not doc then
    callback(nil, {})
    return nil
  end
  local position = params.position or {}
  local keyword = M.keyword_at(doc.bufnr, position.line or 0, position.character or 0)
  if not keyword then
    callback(nil, {})
    return nil
  end

  local lang = rules.get_language(doc)
  local roots = resolve_roots(ctx)
  local cwd = resolve_cwd(ctx, roots)
  local current_path = absolute_path(doc.path, cwd)
  local ctrl = new_controller()
  local include_declaration = not (
    params.context ~= nil and params.context.includeDeclaration == false
  )

  local args = base_args(ctx.settings, false)
  vim.list_extend(args, { '-F', '-w' })
  append_search_tail(args, ctx.settings, nil, keyword, roots)

  local ref_proc = rg.search({ args = args, cwd = cwd }, function(err, matches)
    if err then
      callback(lsp_error(err), nil)
      return
    end
    local items = reference_items(matches or {}, keyword, lang, cwd)
    if include_declaration or not lang or not rules.get_rules(lang) then
      callback(nil, sort_items(items, current_path))
      return
    end

    run_definition(doc, keyword, lang, ctx, roots, cwd, ctrl, function(decl_err, decl_items)
      if decl_err then
        callback(decl_err, nil)
        return
      end
      local declarations = {}
      for _, item in ipairs(decl_items or {}) do
        declarations[item_key(item.loc)] = true
      end
      local filtered = {}
      for _, item in ipairs(items) do
        if not declarations[item_key(item.loc)] then
          filtered[#filtered + 1] = item
        end
      end
      callback(nil, sort_items(filtered, current_path))
    end)
  end)
  ctrl:add(ref_proc)
  return ctrl
end

return M
