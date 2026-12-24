-- Pure helpers for parsing dumb-jump.el and rendering lua/dumb_ls/lang_map.lua.
local M = {}

local STRING_ESCAPES = {
  n = '\n',
  t = '\t',
  r = '\r',
  a = '\a',
  b = '\b',
  f = '\f',
  v = '\v',
  e = '\27',
  s = ' ',
  d = '\127',
  ['\\'] = '\\',
  ['"'] = '"',
}

local function skip_ws(text, pos)
  local i = pos
  local len = #text
  while i <= len do
    local c = text:sub(i, i)
    if c:match('%s') then
      i = i + 1
    elseif c == ';' then
      local nl = text:find('\n', i, true)
      i = nl and nl + 1 or len + 1
    else
      break
    end
  end
  return i
end

local function parse_string(text, pos)
  local i = pos + 1
  local buf = {}
  local len = #text
  while i <= len do
    local c = text:sub(i, i)
    if c == '"' then
      i = i + 1
      break
    elseif c == '\\' then
      local nxt = text:sub(i + 1, i + 1)
      if nxt == '' then
        error('unterminated string escape in dumb-jump.el')
      end
      local mapped = STRING_ESCAPES[nxt]
      if mapped ~= nil then
        buf[#buf + 1] = mapped
      else
        buf[#buf + 1] = nxt
      end
      i = i + 2
    else
      buf[#buf + 1] = c
      i = i + 1
    end
  end
  return table.concat(buf), i
end

local parse_value

local function parse_list(text, pos, close)
  local i = pos + 1
  local list = {}
  while true do
    i = skip_ws(text, i)
    local c = text:sub(i, i)
    if c == '' then
      error('unexpected end of input in dumb-jump.el')
    elseif c == close then
      return list, i + 1
    else
      local value
      value, i = parse_value(text, i)
      list[#list + 1] = value
    end
  end
end

parse_value = function(text, pos)
  local i = skip_ws(text, pos)
  local c = text:sub(i, i)
  if c == '' then
    error('unexpected end of input in dumb-jump.el')
  elseif c == '(' then
    return parse_list(text, i, ')')
  elseif c == '[' then
    return parse_list(text, i, ']')
  elseif c == ')' or c == ']' then
    error('unexpected closing delimiter in dumb-jump.el')
  elseif c == '"' then
    return parse_string(text, i)
  elseif c == "'" then
    return parse_value(text, i + 1)
  else
    local start = i
    while i <= #text do
      local ch = text:sub(i, i)
      if ch:match('[%s%(%)%[%]";\']') then
        break
      end
      i = i + 1
    end
    if i == start then
      error('unexpected character ' .. c .. ' in dumb-jump.el')
    end
    return text:sub(start, i - 1), i
  end
end

--- Parse one S-expression from TEXT starting at POS.
---@param text string
---@param pos integer?
---@return any value
---@return integer next_pos
function M.parse_sexp(text, pos)
  return parse_value(text, pos or 1)
end

local function read_defcustom(text, name)
  local needle = '(defcustom ' .. name
  local start = text:find(needle, 1, true)
  if not start then
    return nil
  end
  return (M.parse_sexp(text, start))
end

local function normalize_lang(lang)
  if lang == 'c++' then
    return 'cpp'
  end
  return lang
end

local function replace_j(regex)
  return (regex:gsub('\\j', function()
    return '($|[^a-zA-Z0-9?*-])'
  end))
end

local function plist_to_map(list)
  local map = {}
  local i = 1
  while i <= #list do
    local key = list[i]
    local value = list[i + 1]
    if type(key) == 'string' and key:sub(1, 1) == ':' then
      map[key:sub(2)] = value
    end
    i = i + 2
  end
  return map
end

local function contains(list, value)
  if type(list) ~= 'table' then
    return false
  end
  for _, item in ipairs(list) do
    if item == value then
      return true
    end
  end
  return false
end

local function add_unique(list, value)
  if value == nil or value == '' or value == 'nil' then
    return
  end
  if not contains(list, value) then
    list[#list + 1] = value
  end
end

local function copy_list(list)
  local out = {}
  for _, value in ipairs(list or {}) do
    if type(value) == 'string' then
      out[#out + 1] = value
    end
  end
  return out
end

local function ensure_language(languages, lang)
  if not languages[lang] then
    languages[lang] = { rg_types = {}, exts = {}, comments = {} }
  end
  return languages[lang]
end

local EXTRA_ALIASES = {
  c = 'cpp',
  cs = 'csharp',
  javascriptreact = 'javascript',
  typescriptreact = 'typescript',
  bash = 'shell',
  shellscript = 'shell',
  zsh = 'shell',
}

--- Extract runtime data from the text of dumb-jump.el.
---@param text string
---@return table
function M.extract(text)
  local languages = {}
  local rules = {}
  local extensions = {}
  local aliases = {}
  local ext_owner = {}

  for alias, lang in pairs(EXTRA_ALIASES) do
    aliases[alias] = lang
  end

  local rules_form = read_defcustom(text, 'dumb-jump-find-rules')
  if rules_form and type(rules_form[3]) == 'table' then
    for _, raw_rule in ipairs(rules_form[3]) do
      local map = plist_to_map(raw_rule)
      if
        type(map.regex) == 'string'
        and type(map.language) == 'string'
        and contains(map.supports, 'rg')
      then
        local lang = normalize_lang(map.language)
        ensure_language(languages, lang)
        local list = rules[lang] or {}
        rules[lang] = list
        list[#list + 1] = {
          type = type(map.type) == 'string' and map.type or '',
          regex = replace_j(map.regex),
          tests = copy_list(map.tests),
          not_ = copy_list(map['not']),
        }
      end
    end
  end

  local exts_form = read_defcustom(text, 'dumb-jump-language-file-exts')
  if exts_form and type(exts_form[3]) == 'table' then
    for _, raw_ext in ipairs(exts_form[3]) do
      local map = plist_to_map(raw_ext)
      if type(map.language) == 'string' and type(map.ext) == 'string' then
        local lang = normalize_lang(map.language)
        local entry = ensure_language(languages, lang)
        local rgtype = map.rgtype
        if type(rgtype) == 'string' and rgtype ~= 'nil' then
          add_unique(entry.rg_types, rgtype)
        else
          add_unique(entry.exts, map.ext)
        end

        local ext = map.ext
        if ext_owner[ext] == nil then
          ext_owner[ext] = lang
        elseif ext_owner[ext] ~= lang then
          ext_owner[ext] = false
        end
      end
    end
  end

  for ext, owner in pairs(ext_owner) do
    if owner then
      extensions[ext] = owner
    end
  end

  local comments_form = read_defcustom(text, 'dumb-jump-language-comments')
  if comments_form and type(comments_form[3]) == 'table' then
    for _, raw_comment in ipairs(comments_form[3]) do
      local map = plist_to_map(raw_comment)
      if type(map.language) == 'string' and type(map.comment) == 'string' then
        local entry = ensure_language(languages, normalize_lang(map.language))
        add_unique(entry.comments, map.comment)
      end
    end
  end

  local aliases_form = read_defcustom(text, 'dumb-jump-language-aliases-alist')
  if aliases_form and type(aliases_form[3]) == 'table' then
    for _, pair in ipairs(aliases_form[3]) do
      if type(pair) == 'table' then
        local alias, target
        for _, token in ipairs(pair) do
          if token ~= '.' then
            if alias == nil then
              alias = token
            else
              target = token
              break
            end
          end
        end
        if type(alias) == 'string' and type(target) == 'string' then
          aliases[alias] = normalize_lang(target)
        end
      end
    end
  end

  for _, entry in pairs(languages) do
    table.sort(entry.rg_types)
  end

  return {
    languages = languages,
    extensions = extensions,
    aliases = aliases,
    rules = rules,
  }
end

--- Extract data and attach source metadata.
---@param text string
---@param url string
---@return table
function M.build(text, url)
  local data = M.extract(text)
  data.source = {
    url = url or '',
    sha256 = vim.fn.sha256(text),
  }
  return data
end

local function lua_quote(s)
  s = tostring(s)
  local escaped = s:gsub('[%z\1-\31\\"]', function(c)
    local map = {
      ['\\'] = '\\\\',
      ['"'] = '\\"',
      ['\n'] = '\\n',
      ['\t'] = '\\t',
      ['\r'] = '\\r',
    }
    return map[c] or string.format('\\%03d', c:byte())
  end)
  return '"' .. escaped .. '"'
end

local function sorted_keys(tbl)
  local keys = {}
  for key in pairs(tbl) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  return keys
end

local function render_string_array(arr)
  local parts = {}
  for _, value in ipairs(arr or {}) do
    parts[#parts + 1] = lua_quote(value)
  end
  return '{ ' .. table.concat(parts, ', ') .. ' }'
end

--- Render deterministic Lua source for lang_map.lua.
---@param data table
---@return string
function M.render(data)
  local out = {}
  local function emit(line)
    out[#out + 1] = line
  end

  emit('-- Generated by scripts/update-lang-map.lua. Do not edit by hand.')
  emit('return {')

  if data.source then
    emit('  source = {')
    emit('    url = ' .. lua_quote(data.source.url or '') .. ',')
    emit('    sha256 = ' .. lua_quote(data.source.sha256 or '') .. ',')
    emit('  },')
  end

  emit('  languages = {')
  for _, lang in ipairs(sorted_keys(data.languages or {})) do
    local entry = data.languages[lang]
    emit('    [' .. lua_quote(lang) .. '] = {')
    emit('      rg_types = ' .. render_string_array(entry.rg_types) .. ',')
    emit('      exts = ' .. render_string_array(entry.exts) .. ',')
    emit('      comments = ' .. render_string_array(entry.comments) .. ',')
    emit('    },')
  end
  emit('  },')

  emit('  extensions = {')
  for _, ext in ipairs(sorted_keys(data.extensions or {})) do
    emit('    [' .. lua_quote(ext) .. '] = ' .. lua_quote(data.extensions[ext]) .. ',')
  end
  emit('  },')

  emit('  aliases = {')
  for _, alias in ipairs(sorted_keys(data.aliases or {})) do
    emit('    [' .. lua_quote(alias) .. '] = ' .. lua_quote(data.aliases[alias]) .. ',')
  end
  emit('  },')

  emit('  rules = {')
  for _, lang in ipairs(sorted_keys(data.rules or {})) do
    emit('    [' .. lua_quote(lang) .. '] = {')
    for _, rule in ipairs(data.rules[lang]) do
      emit('      {')
      emit('        type = ' .. lua_quote(rule.type or '') .. ',')
      emit('        regex = ' .. lua_quote(rule.regex or '') .. ',')
      emit('        tests = ' .. render_string_array(rule.tests) .. ',')
      emit('        not_ = ' .. render_string_array(rule.not_) .. ',')
      emit('      },')
    end
    emit('    },')
  end
  emit('  },')
  emit('}')
  return table.concat(out, '\n') .. '\n'
end

return M
