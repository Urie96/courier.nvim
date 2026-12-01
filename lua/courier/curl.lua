-- courier.nvim — default curl command builder and response parser

local M = {}

local function trim(text) return (text:gsub('^%s+', ''):gsub('%s+$', '')) end

local function parse_curl_headers(header_text)
  local lines = vim.split(header_text, '\n', { plain = true })
  local first_line = lines[1] or ''
  local metadata = {}

  for idx = 2, #lines do
    local line = lines[idx]
    if line ~= '' then
      local key, value = line:match('^([^:]+):%s*(.*)$')
      if key then
        key = trim(key)
        if not metadata[key] then metadata[key] = {} end
        table.insert(metadata[key], trim(value))
      end
    end
  end

  return first_line, metadata
end

local function is_curl_header_block(header_text)
  if not header_text:match('^HTTP/%S+%s+%d%d%d') then return false end

  local lines = vim.split(header_text, '\n', { plain = true })
  for idx = 2, #lines do
    local line = lines[idx]
    if line ~= '' and not line:match('^[^:]+:') then return false end
  end

  return true
end

--- Parse a curl `-i` response into `first_line, metadata, body`.
---
--- Redirect chains produce several header blocks; the last one wins, which is
--- what you actually care about.  Anything that is not a header block is
--- returned verbatim as the body.
---
--- @param stdout string|nil
--- @return string first_line
--- @return table<string, list<string>> metadata
--- @return string body
local function parse_curl_response(stdout)
  local text = (stdout or ''):gsub('\r\n', '\n'):gsub('\r', '\n')
  local header_text, body = text:match('^(.-)\n\n(.*)$')

  if not header_text or not is_curl_header_block(header_text) then return '', {}, text end

  while true do
    local next_header_text, next_body = body:match('^(.-)\n\n(.*)$')
    if not next_header_text or not is_curl_header_block(next_header_text) then break end
    header_text = next_header_text
    body = next_body
  end

  local first_line, metadata = parse_curl_headers(header_text)
  return first_line, metadata, body
end

--- Build a curl command for a parsed request block.
---
--- The request first line must be `METHOD URL`. Metadata entries are sent as
--- HTTP headers, and a non-empty body is passed as a command-line argument.
---
--- @param first_line string
--- @param metadata table<string,list<string>>
--- @param body string|nil
--- @return string[] command
--- @return function parse_fn
function M.build_curl_command(first_line, metadata, body)
  local method, url = first_line:match('^(%S+)%s+(%S+)$')
  if not method or not url then error('curl builder requires first line in the form: METHOD URL') end

  local command = { 'curl', '-sS', '-i', '-X', method }

  local keys = vim.tbl_keys(metadata or {})
  table.sort(keys)
  for _, key in ipairs(keys) do
    local values = metadata[key]
    if type(values) == 'table' then
      for _, value in ipairs(values) do
        table.insert(command, '-H')
        table.insert(command, key .. ': ' .. value)
      end
    else
      table.insert(command, '-H')
      table.insert(command, key .. ': ' .. tostring(values))
    end
  end

  if body and body ~= '' then
    table.insert(command, '--data-raw')
    table.insert(command, body)
  end

  table.insert(command, url)

  return command, M.parse_response
end

--- Public alias so the parser can be unit tested on its own.
M.parse_response = parse_curl_response

return M
