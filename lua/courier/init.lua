-- courier.nvim — deliver a request, show the response
--
-- Filetype: courier          for request files (first line + metadata + body)
-- Filetype: courier_response for the response preview (first line, metadata, body)
--
-- A request block is one command plus the data to send it:
--
--   ###
--   GET https://example.com/users        -- HTTP, sent through curl
--   Accept: application/json
--
--   ###
--   CMD bash                             -- anything else, body becomes stdin
--   ARG: -c
--   ARG: cat
--   ENV: LANG=C.UTF-8
--
-- Blocks are separated by `###`, metadata is `Key: Value`, and everything
-- after the first blank line is the body.  See lua/courier/parse.lua for the
-- full format description.
--
-- Usage:
--   require('courier').run_current()
--   require('courier').inspect_current()   -- show the generated command
--   Or override the default request builder:
--   require('courier').setup({
--     build_request_command = function(first_line, metadata, body)
--       -- Build a command from the parsed request.
--       -- @param first_line  string                First line of the request (required)
--       -- @param metadata    table<string,list>    Metadata key->list of values
--       -- @param body        string|nil            Request body after blank-line separator
--       -- @return command   string[]              Argument list for vim.system
--       -- @return parse_fn  function              Response parser:
--       --   parse_fn(stdout) -> first_line (string), metadata (table), body (string)
--       -- @return exec_opts table|nil             Optional: { stdin = string, env = table }
--       --
--       -- Return nil as command to fall back to the built-in builder
--       -- (CMD -> cmd builder, otherwise curl builder).
--     end,
--   })

local M = {}

local parse = require('courier.parse')
local curl = require('courier.curl')
local cmd = require('courier.cmd')

local state = {
  preview_buf = nil,
  preview_win = nil,
  inspect_buf = nil,
  inspect_win = nil,
  running = false,
  start_time = nil,
  build_fn = nil,
}

local function notify(msg, level) vim.notify(msg, level or vim.log.levels.INFO, { title = 'courier' }) end

--- ── Buffer / window helpers ──────────────────────────────────────────

local function ensure_preview_buffer()
  if state.preview_buf and vim.api.nvim_buf_is_valid(state.preview_buf) then return state.preview_buf end

  local buf = vim.api.nvim_create_buf(false, true)
  state.preview_buf = buf

  pcall(vim.api.nvim_buf_set_name, buf, 'courier-response')

  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  vim.bo[buf].filetype = 'courier_response'

  return buf
end

local function configure_preview_window(win)
  local buf = vim.api.nvim_win_get_buf(win)
  if vim.bo[buf].filetype == 'courier_response' then
    vim.wo[win].foldmethod = 'indent'
  else
    vim.wo[win].foldmethod = 'expr'
    vim.wo[win].foldexpr = 'v:lua.vim.treesitter.foldexpr()'
  end
  vim.wo[win].foldlevel = 99
end

local function resize_preview_equal(current_win)
  if not (state.preview_win and vim.api.nvim_win_is_valid(state.preview_win)) then return end
  if not vim.api.nvim_win_is_valid(current_win) or current_win == state.preview_win then return end

  local total_width = vim.api.nvim_win_get_width(current_win) + vim.api.nvim_win_get_width(state.preview_win)
  pcall(vim.api.nvim_win_set_width, state.preview_win, math.floor(total_width / 2))
end

local function ensure_preview_window()
  local current_win = vim.api.nvim_get_current_win()
  local buf = ensure_preview_buffer()

  if state.preview_win and vim.api.nvim_win_is_valid(state.preview_win) then
    vim.api.nvim_win_set_buf(state.preview_win, buf)
    configure_preview_window(state.preview_win)
    resize_preview_equal(current_win)
    return buf
  end

  vim.cmd('botright vsplit')
  state.preview_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.preview_win, buf)
  configure_preview_window(state.preview_win)
  vim.api.nvim_set_current_win(current_win)
  resize_preview_equal(current_win)

  return buf
end

local function ensure_inspect_buffer()
  if state.inspect_buf and vim.api.nvim_buf_is_valid(state.inspect_buf) then return state.inspect_buf end

  local buf = vim.api.nvim_create_buf(false, true)
  state.inspect_buf = buf

  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  vim.bo[buf].filetype = 'bash'

  return buf
end

local function normalize_buffer_lines(lines)
  local normalized = {}

  for _, line in ipairs(lines) do
    local text = tostring(line):gsub('\r\n', '\n'):gsub('\r', '\n')
    for _, split_line in ipairs(vim.split(text, '\n', { plain = true })) do
      table.insert(normalized, split_line)
    end
  end

  return #normalized == 0 and { '' } or normalized
end

local function open_inspect_window(lines)
  lines = normalize_buffer_lines(lines)

  if state.inspect_win and vim.api.nvim_win_is_valid(state.inspect_win) then
    pcall(vim.api.nvim_win_close, state.inspect_win, true)
  end

  local buf = ensure_inspect_buffer()
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false

  --- Fixed generous sizing for the inspect window.
  local width = math.max(60, math.min(vim.o.columns - 4, math.floor(vim.o.columns * 0.9)))
  local height = math.max(8, math.min(vim.o.lines - 4, math.floor(vim.o.lines * 0.8)))

  state.inspect_win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = 'minimal',
    border = 'rounded',
    title = ' request_command ',
    title_pos = 'center',
  })

  vim.wo[state.inspect_win].wrap = true
  vim.wo[state.inspect_win].cursorline = true

  -- Close with q or <Esc>
  vim.keymap.set('n', 'q', function()
    if state.inspect_win and vim.api.nvim_win_is_valid(state.inspect_win) then
      vim.api.nvim_win_close(state.inspect_win, true)
      state.inspect_win = nil
    end
  end, { buffer = buf, silent = true, nowait = true, desc = 'Close inspect window' })

  vim.keymap.set('n', '<Esc>', function()
    if state.inspect_win and vim.api.nvim_win_is_valid(state.inspect_win) then
      vim.api.nvim_win_close(state.inspect_win, true)
      state.inspect_win = nil
    end
  end, { buffer = buf, silent = true, nowait = true, desc = 'Close inspect window' })
end

--- ── Response display ─────────────────────────────────────────────────

local function set_preview_content(first_line, metadata, body)
  local buf = ensure_preview_window()

  local parts = {}
  table.insert(parts, first_line or '')

  if metadata then
    local keys = vim.tbl_keys(metadata)
    table.sort(keys)
    for _, key in ipairs(keys) do
      local values = metadata[key]
      if type(values) == 'table' then
        for _, value in ipairs(values) do
          table.insert(parts, key .. ': ' .. value)
        end
      else
        -- fallback for scalar values (defensive)
        table.insert(parts, key .. ': ' .. tostring(values))
      end
    end
  end

  table.insert(parts, '')
  table.insert(parts, body or '')

  local text = table.concat(parts, '\n')
  local lines = text == '' and { '' } or vim.split(text, '\n', { plain = true })

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = 'courier_response'
end

--- ── Request parsing ──────────────────────────────────────────────────

--- Parse the request block under the cursor.
---
--- Thin buffer wrapper around `courier.parse.parse_block`.
local function parse_current_request()
  local buf = vim.api.nvim_get_current_buf()
  local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  return parse.parse_block(lines, cursor_line)
end

--- ── Built-in command builder dispatch ────────────────────────────────

--- Choose the built-in builder based on the request first line:
--- `CMD <executable>` goes to the cmd builder, anything else to curl.
local function default_build_fn(first_line, metadata, body)
  if first_line:match('^CMD%s') then return cmd.build_cmd_command(first_line, metadata, body) end
  return curl.build_curl_command(first_line, metadata, body)
end

--- ── Setup (public API) ───────────────────────────────────────────────

--- Configure courier.nvim with an optional user-provided command builder.
---
--- If `build_request_command` is given, it is tried first; returning `nil`
--- as its first value falls back to the built-in builder (CMD -> cmd,
--- otherwise curl).
---
--- @param opts table|nil  May contain `build_request_command` function.
function M.setup(opts)
  opts = opts or {}
  if type(opts) ~= 'table' then error('courier.setup() requires a table argument') end
  if opts.build_request_command ~= nil and type(opts.build_request_command) ~= 'function' then
    error('courier.setup() requires build_request_command to be a function')
  end
  state.build_fn = opts.build_request_command or state.build_fn or default_build_fn
end

local function notify_unresolved_variables(unresolved_variables)
  local unresolved_names = vim.tbl_keys(unresolved_variables or {})
  table.sort(unresolved_names)
  if #unresolved_names > 0 then
    notify('undefined variable(s): ' .. table.concat(unresolved_names, ', '), vim.log.levels.WARN)
  end
end

local function build_current_request()
  local first_line, metadata, body, unresolved_variables = parse_current_request()
  notify_unresolved_variables(unresolved_variables)

  -- Try the user-provided builder first; fall back to the built-in dispatch
  -- when it is unset or returns nil (meaning: not handled).
  local command, parse_fn, exec_opts
  if state.build_fn then
    command, parse_fn, exec_opts = state.build_fn(first_line, metadata, body)
  end
  if not command then
    command, parse_fn, exec_opts = default_build_fn(first_line, metadata, body)
  end

  if type(command) ~= 'table' or #command == 0 then
    error('build_request_command must return a non-empty command array')
  end
  if type(parse_fn) ~= 'function' then
    error('build_request_command must return a parse function as second return value')
  end

  return command, parse_fn, exec_opts
end

local function command_to_inspect_lines(command)
  local shell_parts = {}
  for _, arg in ipairs(command) do
    table.insert(shell_parts, vim.fn.shellescape(tostring(arg)))
  end

  return { table.concat(shell_parts, ' ') }
end

function M.inspect_current()
  local ok, command_or_err = pcall(build_current_request)
  if not ok then
    notify(command_or_err, vim.log.levels.ERROR)
    return
  end

  open_inspect_window(command_to_inspect_lines(command_or_err))
end

--- Show the generated request command in the response/preview window.
function M.inspect_in_response()
  local ok, command_or_err = pcall(build_current_request)
  if not ok then
    notify(command_or_err, vim.log.levels.ERROR)
    return
  end

  local shell_line =
    table.concat(vim.tbl_map(function(arg) return vim.fn.shellescape(tostring(arg)) end, command_or_err), ' ')

  set_preview_content('', {}, shell_line)
end

--- ── Run current request ──────────────────────────────────────────────

function M.run_current()
  if state.running then
    notify('request already running', vim.log.levels.WARN)
    return
  end

  local ok_build, command, parse_fn, exec_opts = pcall(build_current_request)
  if not ok_build then
    notify(command, vim.log.levels.ERROR)
    return
  end

  local executable = command[1]
  if vim.fn.executable(executable) == 0 then
    notify('command is not executable: ' .. executable, vim.log.levels.ERROR)
    return
  end

  -- Execute ───────────────────────────────────────────────────────────
  state.running = true
  state.start_time = vim.uv.now()
  set_preview_content('', {}, '{"_status": "loading"}')

  local sys_opts = { text = true }
  if exec_opts then
    if exec_opts.stdin ~= nil then sys_opts.stdin = exec_opts.stdin end
    if exec_opts.env ~= nil then sys_opts.env = exec_opts.env end
  end

  local spawn_ok, spawn_err = pcall(vim.system, command, sys_opts, function(result)
    state.running = false
    vim.schedule(function()
      -- Parse the response via the user-provided parse function
      local ok_resp, resp_first_line, resp_metadata, resp_body = pcall(parse_fn, result.stdout or '')
      if not ok_resp then
        notify('parse function error: ' .. tostring(resp_first_line), vim.log.levels.WARN)
        set_preview_content('', {}, result.stdout or '')
      else
        set_preview_content(resp_first_line, resp_metadata, resp_body)
      end

      -- Notify on non-zero exit or stderr output
      if result.code ~= 0 or (result.stderr and result.stderr ~= '') then
        local messages = {}
        if result.code ~= 0 then table.insert(messages, ('exit code: %d'):format(result.code)) end
        if result.stderr and result.stderr ~= '' then table.insert(messages, result.stderr) end
        notify(table.concat(messages, '\n'), result.code ~= 0 and vim.log.levels.ERROR or vim.log.levels.WARN)
      end
    end)
  end)

  if not spawn_ok then
    state.running = false
    notify(spawn_err, vim.log.levels.ERROR)
  end
end

return M
