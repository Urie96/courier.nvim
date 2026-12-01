-- End-to-end tests: real buffers, a real child process, and the preview window.

local courier = require('courier')

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

--- Capture notifications so a test can assert on them and the output stays clean.
local notifications = {}
local original_notify = vim.notify

local T = new_set({
  hooks = {
    pre_case = function()
      notifications = {}
      vim.notify = function(msg, level) table.insert(notifications, { msg = msg, level = level }) end
    end,
    post_case = function()
      vim.notify = original_notify

      -- Drop the buffers created by the case so the next one starts clean.
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == '' then
          pcall(vim.api.nvim_buf_delete, buf, { force = true })
        end
      end
    end,
  },
})

--- Helpers ──────────────────────────────────────────────────────────────

local function set_request(lines)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = 'courier'
  -- Cursor inside the block, like a user pressing <CR> on the request.
  vim.api.nvim_win_set_cursor(0, { #lines, 1 })
  return buf
end

local function preview_lines()
  local buf = vim.fn.bufnr('courier-response')
  if buf == -1 then return nil end
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

--- Run the request in `lines` and wait for the preview buffer to settle.
---
--- Compares against the previous content too, so a slow or failed run cannot
--- silently pass by matching the output of the previous case.
local function run(lines)
  set_request(lines)
  local before = preview_lines()

  courier.run_current()

  local ok = vim.wait(5000, function()
    local current = preview_lines()
    if current == nil then return false end
    if vim.tbl_contains(current, '{"_status": "loading"}') then return false end
    return not vim.deep_equal(current, before)
  end, 20)

  assert(ok, 'timed out waiting for the request to finish')
  return preview_lines()
end

--- Running requests ─────────────────────────────────────────────────────

T['runs a CMD block and shows stdout in the preview'] = function()
  eq(run({ 'CMD bash', 'ARG: -c', 'ARG: echo hello' }), { 'CMD bash', '', 'hello', '' })
end

T['body is passed to the command on stdin'] = function()
  eq(run({ 'CMD cat', '', 'from stdin' }), { 'CMD cat', '', 'from stdin' })
end

T['ENV metadata reaches the child process'] = function()
  eq(
    run({ 'CMD bash', 'ARG: -c', 'ARG: echo "$COURIER_TEST_ENV"', 'ENV: COURIER_TEST_ENV=from-env' }),
    { 'CMD bash', '', 'from-env', '' }
  )
end

T['variables are expanded before running'] = function()
  eq(
    run({ '@who = world', '###', 'CMD bash', 'ARG: -c', 'ARG: echo hello {{who}}' }),
    { 'CMD bash', '', 'hello world', '' }
  )
end

T['stderr and a non-zero exit code are reported'] = function()
  run({ 'CMD bash', 'ARG: -c', 'ARG: echo oops >&2; exit 3' })

  local messages = vim.tbl_map(function(notification) return notification.msg end, notifications)
  local joined = table.concat(messages, '\n')

  assert(joined:find('exit code: 3', 1, true) ~= nil, joined)
  assert(joined:find('oops', 1, true) ~= nil, joined)
end

--- Inspecting ───────────────────────────────────────────────────────────

T['inspect_current opens the generated command in a floating window'] = function()
  set_request({ 'POST https://example.com/users', 'Accept: text/plain', '', '{"a":1}' })

  courier.inspect_current()

  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  local filetype = vim.bo[buf].filetype

  vim.api.nvim_win_close(win, true)

  eq(filetype, 'bash')
  assert(text:find('curl', 1, true) ~= nil, 'expected a curl command, got: ' .. text)
  assert(text:find('%-X', 1, false) ~= nil, 'expected a method flag, got: ' .. text)
  assert(text:find('POST', 1, true) ~= nil, 'expected the method, got: ' .. text)
  assert(text:find('https://example.com/users', 1, true) ~= nil, 'expected the url, got: ' .. text)
end

T['inspect_in_response reuses the preview window'] = function()
  set_request({ 'CMD bash', 'ARG: -c', 'ARG: echo hi' })

  courier.inspect_in_response()

  local text = table.concat(preview_lines(), '\n')

  assert(text:find('bash', 1, true) ~= nil, 'expected the command, got: ' .. text)
end

--- Error handling ───────────────────────────────────────────────────────

T['an invalid request notifies instead of throwing'] = function()
  set_request({ 'GET' })

  courier.run_current()

  eq(#notifications, 1)
  eq(notifications[1].level, vim.log.levels.ERROR)
  assert(notifications[1].msg:find('two parts', 1, true) ~= nil, notifications[1].msg)
end

T['a non executable command notifies instead of throwing'] = function()
  set_request({ 'CMD definitely-not-installed-courier-test' })

  courier.run_current()

  eq(#notifications, 1)
  assert(notifications[1].msg:find('not executable', 1, true) ~= nil, notifications[1].msg)
end

return T
