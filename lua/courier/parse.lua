-- courier.nvim — request block parsing
--
-- Pure, buffer-free parsing: everything here takes a list of lines (and a
-- cursor line) and returns plain Lua values.  Keeping it free of window and
-- buffer APIs is what makes it unit-testable (see tests/parse_spec.lua).
--
-- File format:
--
--   @base = https://example.com      -- variables (whole file + block header)
--   ###                              -- block separator
--   GET {{base}}/users               -- first line: exactly two parts
--   Accept: application/json         -- metadata: Key: Value
--   X-Tag: a
--   X-Tag: b                         -- duplicate keys become a list
--                                    -- blank line separates header and body
--   {"name": "..."}                  -- body (optional)

local M = {}

local function trim(text) return (text:gsub('^%s+', ''):gsub('%s+$', '')) end

local function is_blank(line) return line == nil or line:match('^%s*$') ~= nil end

local function is_separator(line) return line ~= nil and line:match('^%s*###') ~= nil end

local function is_comment(line) return line ~= nil and not is_separator(line) and line:match('^%s*#') ~= nil end

local function parse_metadata_line(line, line_nr)
  local key, value = line:match('^%s*([^:]+)%s*:%s*(.-)%s*$')
  if not key then error(('invalid metadata at line %d: %s'):format(line_nr, line)) end
  return trim(key), trim(value)
end

local function decode_basic_variable_escapes(value)
  local escapes = {
    n = '\n',
    r = '\r',
    t = '\t',
    ['"'] = '"',
    ["'"] = "'",
    ['\\'] = '\\',
  }

  return (value:gsub('\\(.)', function(char) return escapes[char] or ('\\' .. char) end))
end

local function parse_variable_value(raw_value, line_nr)
  local value = trim(raw_value)
  local quote = value:sub(1, 1)

  if quote == '"' then
    local ok, decoded = pcall(vim.json.decode, value)
    if not ok or type(decoded) ~= 'string' then
      error(('invalid quoted variable value at line %d: %s'):format(line_nr, value))
    end
    return decoded
  end

  if quote == "'" then
    if value:sub(-1) ~= "'" then error(('invalid quoted variable value at line %d: %s'):format(line_nr, value)) end
    return decode_basic_variable_escapes(value:sub(2, -2))
  end

  return decode_basic_variable_escapes(value)
end

local function parse_variable_declaration(line, line_nr)
  local name, value = line:match('^%s*@([%w_.%-]+)%s*=%s*(.-)%s*$')
  if name then return name, parse_variable_value(value, line_nr) end
  if line:match('^%s*@') then error(('invalid variable declaration at line %d: %s'):format(line_nr, line)) end
  return nil, nil
end

local function is_variable_declaration(line) return line ~= nil and line:match('^%s*@[%w_.%-]+%s*=') ~= nil end

--- Expand `{{name}}` placeholders.
---
--- Resolution order: variables declared in the file, then the process
--- environment.  Unknown names are left untouched and reported through
--- `unresolved_variables` so the caller can warn about them.
---
--- @param text string|nil
--- @param variables table<string,string>
--- @param unresolved_variables table<string,true>
--- @return string|nil
function M.replace_variables_in_text(text, variables, unresolved_variables)
  if text == nil then return nil end

  return (
    text:gsub('({{%s*([%w_.%-]+)%s*}})', function(placeholder, name)
      local value = variables[name]
      if value == nil then
        -- Fall back to system environment variables
        value = vim.env[name]
      end
      if value == nil then
        unresolved_variables[name] = true
        return placeholder
      end
      return value
    end)
  )
end

local function collect_variable_declarations(lines, start_line, end_line, variables, unresolved_variables)
  while start_line <= end_line and is_blank(lines[start_line]) do
    start_line = start_line + 1
  end
  while end_line >= start_line and is_blank(lines[end_line]) do
    end_line = end_line - 1
  end

  local header_end = end_line
  for line_nr = start_line, end_line do
    if is_blank(lines[line_nr]) then
      header_end = line_nr - 1
      break
    end
  end

  for line_nr = start_line, header_end do
    local line = lines[line_nr]
    if not is_comment(line) then
      local name, value = parse_variable_declaration(line, line_nr)
      if name then variables[name] = M.replace_variables_in_text(value, variables, unresolved_variables) end
    end
  end
end

local function collect_variables(lines, block_start, block_header_end)
  local variables = {}
  local unresolved_variables = {}
  local first_separator = nil

  for line_nr = 1, #lines do
    if is_separator(lines[line_nr]) then
      first_separator = line_nr
      break
    end
  end

  -- File-level variables live above the first separator and are shared by
  -- every block below them.
  if first_separator and first_separator > 1 then
    collect_variable_declarations(lines, 1, first_separator - 1, variables, unresolved_variables)
  end

  collect_variable_declarations(lines, block_start, block_header_end, variables, unresolved_variables)

  return variables, unresolved_variables
end

local function replace_variables_in_lines(lines, variables, unresolved_variables)
  local replaced_lines = {}
  for _, line in ipairs(lines) do
    local replaced = M.replace_variables_in_text(line, variables, unresolved_variables)
    for _, replaced_line in ipairs(vim.split(replaced, '\n', { plain = true })) do
      table.insert(replaced_lines, replaced_line)
    end
  end
  return replaced_lines
end

--- Find the `###`-delimited block that contains `cursor_line`.
---
--- A cursor sitting directly on a separator belongs to the block *below* it.
---
--- @param lines string[]
--- @param cursor_line integer  1-indexed
--- @return integer block_start, integer block_end  1-indexed, inclusive
function M.get_block_range(lines, cursor_line)
  local block_start
  if is_separator(lines[cursor_line]) then
    block_start = cursor_line + 1
  else
    local previous_separator = nil
    for line_nr = cursor_line, 1, -1 do
      if is_separator(lines[line_nr]) then
        previous_separator = line_nr
        break
      end
    end
    block_start = previous_separator and (previous_separator + 1) or 1
  end

  local next_separator = nil
  for line_nr = block_start, #lines do
    if is_separator(lines[line_nr]) then
      next_separator = line_nr
      break
    end
  end

  local block_end = next_separator and (next_separator - 1) or #lines

  while block_start <= block_end and is_blank(lines[block_start]) do
    block_start = block_start + 1
  end
  while block_end >= block_start and is_blank(lines[block_end]) do
    block_end = block_end - 1
  end

  if block_start > block_end then error('empty request block') end

  return block_start, block_end
end

--- Parse the request block containing `cursor_line`.
---
--- Returns `first_line, metadata, body, unresolved_variables` where:
---   - first_line (string)  first non-blank, non-comment line (required)
---   - metadata   (table<string, list<string>>)
---   - body       (string)  everything after the first blank line, or `''`
---   - unresolved_variables (table<string, true>)
---
--- Raises on malformed input; callers are expected to `pcall` it.
---
--- @param lines string[]
--- @param cursor_line integer|nil  defaults to 1
--- @return string first_line
--- @return table<string, list<string>> metadata
--- @return string body
--- @return table<string,true> unresolved_variables
function M.parse_block(lines, cursor_line)
  cursor_line = cursor_line or 1
  local block_start, block_end = M.get_block_range(lines, cursor_line)

  local block_lines = {}
  for line_nr = block_start, block_end do
    table.insert(block_lines, lines[line_nr])
  end

  -- Collect variables from the original header range, then expand before
  -- parsing the request. Expansion may introduce new header/body lines.
  local original_separator_idx = nil
  for idx, line in ipairs(block_lines) do
    if is_blank(line) then
      original_separator_idx = idx
      break
    end
  end

  local original_header_end = original_separator_idx and (original_separator_idx - 1) or #block_lines
  local variables, unresolved_variables = collect_variables(lines, block_start, block_start + original_header_end - 1)
  block_lines = replace_variables_in_lines(block_lines, variables, unresolved_variables)

  -- Find the first blank line – it separates header (first line + metadata)
  -- from the optional body.
  local separator_idx = nil
  for idx, line in ipairs(block_lines) do
    if is_blank(line) then
      separator_idx = idx
      break
    end
  end

  local header_end = separator_idx and (separator_idx - 1) or #block_lines

  -- ── First line (required) ──────────────────────────────────────────
  local first_line = nil
  local first_line_idx = nil
  for idx = 1, header_end do
    local line = block_lines[idx]
    if not is_blank(line) and not is_comment(line) and not is_variable_declaration(line) then
      first_line = line
      first_line_idx = idx
      break
    end
  end
  if not first_line then error('missing required first line') end

  -- Validate first line has exactly two parts separated by whitespace
  -- e.g. "GET https://example.com" or "CMD bash"
  local parts = vim.split(first_line, '%s+')
  if #parts ~= 2 then
    error(
      ('first line must have exactly two parts (e.g. "GET https://example.com"), got %d: %s'):format(#parts, first_line)
    )
  end

  -- ── Metadata (optional, duplicate keys → list) ─────────────────────
  local metadata = {}
  for idx = first_line_idx + 1, header_end do
    local line = block_lines[idx]
    if not is_blank(line) and not is_comment(line) and not is_variable_declaration(line) then
      local key, value = parse_metadata_line(line, block_start + idx - 1)
      if not metadata[key] then metadata[key] = {} end
      table.insert(metadata[key], value)
    end
  end

  -- ── Body (optional) ────────────────────────────────────────────────
  local body = ''
  if separator_idx then
    local body_lines = {}
    for idx = separator_idx + 1, #block_lines do
      table.insert(body_lines, block_lines[idx])
    end
    body = table.concat(body_lines, '\n')
  end

  return first_line, metadata, body, unresolved_variables
end

return M
