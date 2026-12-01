-- Tests for courier.cmd — the built-in "run an arbitrary executable" builder.

local cmd = require('courier.cmd')

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local T = new_set()

--- Capture vim.notify instead of spamming the test output.
local function with_notifications(fn)
  local original = vim.notify
  local captured = {}
  vim.notify = function(msg, level) table.insert(captured, { msg = msg, level = level }) end
  local ok, err = pcall(fn)
  vim.notify = original
  if not ok then error(err, 0) end
  return captured
end

T['builds the command, env and stdin'] = function()
  local command, _, exec_opts = cmd.build_cmd_command('CMD bash', {
    ARG = { '-c', 'echo hello' },
    ENV = { 'LANG=C.UTF-8', 'COURIER=1' },
  }, 'payload')

  eq(command, { 'bash', '-c', 'echo hello' })
  eq(exec_opts.env, { LANG = 'C.UTF-8', COURIER = '1' })
  eq(exec_opts.stdin, 'payload')
end

T['arguments keep their order'] = function()
  local command = cmd.build_cmd_command('CMD printf', { ARG = { '%s-%s', 'a', 'b' } }, nil)

  eq(command, { 'printf', '%s-%s', 'a', 'b' })
end

T['missing body becomes empty stdin'] = function()
  local _, _, exec_opts = cmd.build_cmd_command('CMD cat', {}, nil)

  eq(exec_opts.stdin, '')
end

T['parse function echoes the first line'] = function()
  local _, parse_fn = cmd.build_cmd_command('CMD echo', { ARG = { 'hi' } }, nil)
  local first_line, metadata, body = parse_fn('hi\n')

  eq(first_line, 'CMD echo')
  eq(metadata, {})
  eq(body, 'hi\n')
end

T['rejects a malformed first line'] = function()
  local ok, err = pcall(cmd.build_cmd_command, 'CMD', {})

  eq(ok, false)
  assert(tostring(err):find('CMD <executable>', 1, true) ~= nil)
end

T['rejects an invalid ENV entry'] = function()
  local ok, err = pcall(cmd.build_cmd_command, 'CMD bash', { ENV = { 'not-a-pair' } })

  eq(ok, false)
  assert(tostring(err):find('KEY=VALUE', 1, true) ~= nil)
end

T['warns about unknown metadata keys'] = function()
  local captured = with_notifications(function() cmd.build_cmd_command('CMD bash', { STDIN = { 'x' } }, nil) end)

  eq(#captured, 1)
  assert(captured[1].msg:find('STDIN', 1, true) ~= nil)
  eq(captured[1].level, vim.log.levels.WARN)
end

return T
