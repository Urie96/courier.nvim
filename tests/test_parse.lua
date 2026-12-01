-- Tests for courier.parse — the pure, buffer-free half of the plugin.

local parse = require('courier.parse')

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local T = new_set()

--- Helpers ──────────────────────────────────────────────────────────────

local function parse_ok(lines, cursor_line)
  local ok, first_line, metadata, body, unresolved = pcall(parse.parse_block, lines, cursor_line or 1)
  assert(ok, 'expected parse to succeed, got error: ' .. tostring(first_line))
  return first_line, metadata, body, unresolved
end

--- Returns the error message without the "file.lua:123: " prefix Lua adds.
local function parse_err(lines, cursor_line)
  local ok, err = pcall(parse.parse_block, lines, cursor_line or 1)
  eq(ok, false)
  return (tostring(err):gsub('^.*:%d+: ', ''))
end

--- Blocks and headlines ─────────────────────────────────────────────────

T['first line'] = function()
  local first_line, metadata, body, unresolved = parse_ok({ 'GET https://example.com/users' })

  eq(first_line, 'GET https://example.com/users')
  eq(metadata, {})
  eq(body, '')
  eq(unresolved, {})
end

T['metadata'] = function()
  local _, metadata = parse_ok({
    'POST https://example.com/users',
    'Content-Type: application/json',
    'X-Tag: a',
    'X-Tag: b',
  })

  eq(metadata['Content-Type'], { 'application/json' })
  eq(metadata['X-Tag'], { 'a', 'b' })
end

T['body'] = function()
  local _, _, body = parse_ok({
    'POST https://example.com/users',
    'Content-Type: application/json',
    '',
    '{',
    '  "name": "courier"',
    '}',
  })

  eq(body, '{\n  "name": "courier"\n}')
end

T['comments and variable declarations are not headlines'] = function()
  local first_line, metadata = parse_ok({
    '# leading comment',
    '@host = example.com',
    'GET https://{{host}}/users',
    '# another comment',
    'Accept: text/plain',
  })

  eq(first_line, 'GET https://example.com/users')
  eq(metadata, { Accept = { 'text/plain' } })
end

--- Block selection via ### -------------------------------------------------

T['cursor on a separator selects the block below'] = function()
  local lines = { '###', 'GET https://example.com/a', '###', 'POST https://example.com/b' }

  eq(parse_ok(lines, 1), 'GET https://example.com/a')
  eq(parse_ok(lines, 2), 'GET https://example.com/a')
  eq(parse_ok(lines, 3), 'POST https://example.com/b')
  eq(parse_ok(lines, 4), 'POST https://example.com/b')
end

T['separator inside a body terminates the block'] = function()
  local _, _, body = parse_ok({
    'POST https://example.com/a',
    '',
    'body-a',
    '###',
    'POST https://example.com/b',
  })

  eq(body, 'body-a')
end

--- Variables ────────────────────────────────────────────────────────────

T['file level variables are visible to every block'] = function()
  local lines = {
    '@host = example.com',
    '@path = /users',
    '###',
    'GET https://{{host}}{{path}}',
    '###',
    'GET https://{{host}}/other',
  }

  eq(parse_ok(lines, 4), 'GET https://example.com/users')
  eq(parse_ok(lines, 6), 'GET https://example.com/other')
end

T['block level variables override file level ones'] = function()
  local lines = {
    '@host = example.com',
    '###',
    '@host = override.test',
    'GET https://{{host}}/x',
  }

  eq(parse_ok(lines, 4), 'GET https://override.test/x')
end

T['variables expand inside metadata and body'] = function()
  local _, metadata, body = parse_ok({
    '@token = abc123',
    'POST https://example.com/x',
    'Authorization: Bearer {{token}}',
    '',
    '{"token": "{{token}}"}',
  })

  eq(metadata.Authorization, { 'Bearer abc123' })
  eq(body, '{"token": "abc123"}')
end

T['quoted variable values'] = function()
  local lines = {
    [[@double = "a\tb"]],
    [[@single = 'c\td']],
    'GET https://example.com/x',
    'X: {{double}}',
    'Y: {{single}}',
  }

  local _, metadata = parse_ok(lines)

  eq(metadata.X, { 'a\tb' })
  eq(metadata.Y, { 'c\td' })
end

T['environment variables are used as a fallback'] = function()
  local previous = vim.env.COURIER_TEST_HOST
  vim.env.COURIER_TEST_HOST = 'env.example.com'

  local first_line, _, _, unresolved = parse_ok({ 'GET https://{{COURIER_TEST_HOST}}/x' })

  vim.env.COURIER_TEST_HOST = previous

  eq(first_line, 'GET https://env.example.com/x')
  eq(unresolved, {})
end

T['unresolved variables are reported and left in place'] = function()
  local first_line, _, _, unresolved = parse_ok({ 'GET https://{{nowhere_defined}}/x' })

  eq(first_line, 'GET https://{{nowhere_defined}}/x')
  eq(unresolved, { nowhere_defined = true })
end

--- Errors ───────────────────────────────────────────────────────────────

T['errors'] = new_set()

T['errors']['empty buffer'] = function() eq(parse_err({}), 'empty request block') end

T['errors']['no first line'] = function()
  eq(parse_err({ '# just a comment', '', 'not a header' }), 'missing required first line')
end

T['errors']['first line needs exactly two parts'] = function()
  local single = parse_err({ 'GET' })
  local triple = parse_err({ 'GET https://example.com extra' })

  assert(single:find('exactly two parts', 1, true) ~= nil, single)
  assert(triple:find('exactly two parts', 1, true) ~= nil, triple)
end

T['errors']['metadata without a colon'] = function()
  local err = parse_err({ 'GET https://example.com', 'not-a-header' })

  assert(err:find('invalid metadata', 1, true) ~= nil, err)
end

T['errors']['invalid variable declaration'] = function()
  local err = parse_err({ '@broken', 'GET https://example.com' })

  assert(err:find('invalid variable declaration', 1, true) ~= nil, err)
end

return T
