-- Rule lookup, keyword escaping and language metadata helpers.
local lang_map = require('dumb_ls.lang_map')

local M = {}

local SPECIAL = {
  ['\\'] = true,
  ['.'] = true,
  ['^'] = true,
  ['$'] = true,
  ['|'] = true,
  ['('] = true,
  [')'] = true,
  ['['] = true,
  [']'] = true,
  ['{'] = true,
  ['}'] = true,
  ['*'] = true,
  ['+'] = true,
  ['?'] = true,
  ['-'] = true,
}

local sorted_extensions = {}
for ext in pairs(lang_map.extensions) do
  sorted_extensions[#sorted_extensions + 1] = ext
end
table.sort(sorted_extensions, function(a, b)
  if #a ~= #b then
    return #a > #b
  end
  return a < b
end)

--- Resolve the dumb-jump language for a document.
---@param doc { path?: string, language_id?: string }?
---@return string|nil
function M.get_language(doc)
  local path = doc and doc.path or ''
  local basename = path:match('([^/\\]+)$') or path
  if basename ~= '' then
    for _, ext in ipairs(sorted_extensions) do
      local suffix = '.' .. ext
      if #basename >= #suffix and basename:sub(-#suffix) == suffix then
        return lang_map.extensions[ext]
      end
    end
  end

  local language_id = doc and doc.language_id
  if type(language_id) == 'string' and language_id ~= '' then
    local lang = lang_map.aliases[language_id] or language_id
    if lang == 'c++' then
      lang = 'cpp'
    end
    if lang_map.languages[lang] or lang_map.rules[lang] then
      return lang
    end
  end
  return nil
end

---@param lang string
---@return table|nil
function M.get_rules(lang)
  return lang_map.rules[lang]
end

---@param lang string
---@return string[]
function M.get_comments(lang)
  local entry = lang_map.languages[lang]
  if not entry or not entry.comments then
    return {}
  end
  return vim.deepcopy(entry.comments)
end

--- Build ripgrep file filtering arguments for a language.
---@param lang string
---@return string[]
function M.get_rg_filter(lang)
  local entry = lang_map.languages[lang]
  local args = {}
  if not entry then
    return args
  end
  if #entry.rg_types > 0 then
    for _, rg_type in ipairs(entry.rg_types) do
      args[#args + 1] = '-t'
      args[#args + 1] = rg_type
    end
  elseif #entry.exts > 0 then
    local exts = vim.deepcopy(entry.exts)
    table.sort(exts)
    for _, ext in ipairs(exts) do
      args[#args + 1] = '-g'
      args[#args + 1] = '*.' .. ext
    end
  end
  return args
end

--- Escape PCRE metacharacters in a literal keyword.
---@param keyword string
---@return string
function M.escape(keyword)
  return (keyword:gsub('.', function(c)
    if SPECIAL[c] then
      return '\\' .. c
    end
    return c
  end))
end

--- Fill a dumb-jump regex template with a keyword.
---@param template string
---@param keyword string
---@return string
function M.populate(template, keyword)
  local escaped = M.escape(keyword)
  return (template:gsub('JJJ', function()
    return escaped
  end))
end

---@return string[]
function M.known_languages()
  local langs = vim.tbl_keys(lang_map.rules)
  table.sort(langs)
  return langs
end

return M
