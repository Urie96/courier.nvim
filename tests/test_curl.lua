-- Tests for courier.curl — the built-in HTTP/curl builder and parser.

local curl = require('courier.curl')

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local T = new_set()

--- Command building ─────────────────────────────────────────────────────

T['builds a GET without a body'] = function()
  local command = curl.build_curl_command('GET https://example.com/users', {})

  eq(command, { 'curl', '-sS', '-i', '-X', 'GET', 'https://example.com/users' })
end

T['headers are sorted and repeatable'] = function()
  local command = curl.build_curl_command('POST https://example.com/users', {
    ['Content-Type'] = { 'application/json' },
    Accept = { 'text/plain', 'application/json' },
  })

  eq(command, {
    'curl',
    '-sS',
    '-i',
    '-X',
    'POST',
    '-H',
    'Accept: text/plain',
    '-H',
    'Accept: application/json',
    '-H',
    'Content-Type: application/json',
    'https://example.com/users',
  })
end

T['body becomes --data-raw'] = function()
  local command = curl.build_curl_command('POST https://example.com/users', {}, '{"a":1}')

  local tail = { command[#command - 2], command[#command - 1], command[#command] }

  eq(tail, { '--data-raw', '{"a":1}', 'https://example.com/users' })
end

T['empty body is not sent'] = function()
  local command = curl.build_curl_command('POST https://example.com/users', {}, '')

  eq(vim.tbl_contains(command, '--data-raw'), false)
end

T['rejects a malformed first line'] = function()
  local ok, err = pcall(curl.build_curl_command, 'GET', {})

  eq(ok, false)
  assert(tostring(err):find('METHOD URL', 1, true) ~= nil)
end

--- Response parsing ────────────────────────────────────────────────────

T['parses status line, headers and body'] = function()
  local first_line, metadata, body =
    curl.parse_response('HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nX-Len: 2\r\n\r\n{"ok":true}\n')

  eq(first_line, 'HTTP/1.1 200 OK')
  eq(metadata, { ['Content-Type'] = { 'application/json' }, ['X-Len'] = { '2' } })
  eq(body, '{"ok":true}\n')
end

T['keeps the last header block of a redirect chain'] = function()
  local stdout = table.concat({
    'HTTP/1.1 301 Moved Permanently',
    'Location: https://example.com/next',
    '',
    'HTTP/1.1 200 OK',
    'Content-Type: text/plain',
    '',
    'hello',
  }, '\n')

  local first_line, metadata, body = curl.parse_response(stdout)

  eq(first_line, 'HTTP/1.1 200 OK')
  eq(metadata, { ['Content-Type'] = { 'text/plain' } })
  eq(body, 'hello')
end

T['passes through output that is not a response'] = function()
  local first_line, metadata, body = curl.parse_response('curl: (6) could not resolve host\n')

  eq(first_line, '')
  eq(metadata, {})
  eq(body, 'curl: (6) could not resolve host\n')
end

T['empty stdout'] = function()
  eq({ curl.parse_response('') }, { '', {}, '' })

  local first_line, metadata, body = curl.parse_response(nil)
  eq({ first_line, metadata, body }, { '', {}, '' })
end

return T
