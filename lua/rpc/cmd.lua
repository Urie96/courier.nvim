-- rpc.nvim — default cmd command builder
--
-- Request format:
--   CMD <executable>      First line (two parts only)
--   ARG: <argument>       One command-line argument per value (repeated)
--   ENV: KEY=value        Environment variable for the process
--
-- The body is passed to the process as stdin (empty string when absent).
-- Unknown metadata keys are warned about and ignored.
-- stdout is shown in the response area; stderr goes through notifications.

local M = {}

local function notify(msg, level) vim.notify(msg, level or vim.log.levels.INFO, { title = 'rpc' }) end

--- Build a command for a CMD request block.
---
--- The request first line must be `CMD <executable>`. `ARG:` values are
--- appended as command-line arguments (each value is a single argument),
--- `ENV: KEY=value` entries become environment variables (merged with the
--- parent environment by vim.system), and the body is passed as stdin.
---
--- @param first_line string
--- @param metadata table<string,list<string>>
--- @param body string|nil
--- @return string[] command
--- @return function parse_fn
--- @return table exec_opts  `{ stdin = string, env = table<string,string> }`
function M.build_cmd_command(first_line, metadata, body)
  local executable = first_line:match '^CMD%s+(%S+)$'
  if not executable then error 'cmd builder requires first line in the form: CMD <executable>' end

  -- Echo the request first line (e.g. `CMD bash`) so the preview renders
  -- a proper header line instead of leading blank lines.
  local function parse_cmd_response(stdout)
    return first_line, {}, stdout or ''
  end

  local command = { executable }
  local env = {}

  local keys = vim.tbl_keys(metadata or {})
  table.sort(keys)
  for _, key in ipairs(keys) do
    local values = metadata[key]
    if type(values) ~= 'table' then values = { values } end

    if key == 'ARG' then
      for _, value in ipairs(values) do
        table.insert(command, value)
      end
    elseif key == 'ENV' then
      for _, value in ipairs(values) do
        local name, val = value:match '^([%a_][%w_]*)=(.*)$'
        if not name then
          error(('cmd builder: invalid ENV entry (expected KEY=VALUE): %s'):format(value))
        end
        env[name] = val
      end
    else
      notify(('cmd builder: unknown metadata key ignored: %s'):format(key), vim.log.levels.WARN)
    end
  end

  return command, parse_cmd_response, { stdin = body or '', env = env }
end

return M
