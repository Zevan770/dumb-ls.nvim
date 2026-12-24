-- Asynchronous ripgrep JSON wrapper built on vim.system.
local M = {}

local function trim(s)
  return (tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', ''))
end

local function parse_stdout(stdout)
  local matches = {}
  for line in (stdout or ''):gmatch('[^\n]+') do
    local ok, msg = pcall(vim.json.decode, line)
    if ok and type(msg) == 'table' and msg.type == 'match' and type(msg.data) == 'table' then
      local data = msg.data
      matches[#matches + 1] = {
        path = data.path and data.path.text or '',
        line = data.line_number or 1,
        lines = data.lines and data.lines.text or '',
        absolute_offset = data.absolute_offset or 0,
        submatches = data.submatches or {},
      }
    end
  end
  return matches
end

--- Run ripgrep and parse JSON match events.
---@param opts { args: string[], cwd?: string, text?: string }
---@param callback fun(err: table?, matches: table[]?)
---@return vim.SystemObj?
function M.search(opts, callback)
  local sys_opts = { cwd = opts.cwd, text = true }
  if opts.text ~= nil then
    sys_opts.stdin = opts.text
  end

  local ok, proc = pcall(vim.system, opts.args, sys_opts, function(obj)
    if obj.signal ~= 0 then
      callback({
        message = 'rg terminated by signal ' .. tostring(obj.signal),
        signal = obj.signal,
        exit_code = obj.code,
      }, nil)
      return
    end
    local code = obj.code or 0
    if code == 0 or code == 1 then
      callback(nil, parse_stdout(obj.stdout))
    else
      local message = trim(obj.stderr)
      if message == '' then
        message = 'rg exited with code ' .. tostring(code)
      end
      callback({ exit_code = code, message = message }, nil)
    end
  end)

  if not ok then
    callback({ message = tostring(proc) }, nil)
    return nil
  end
  return proc
end

return M
