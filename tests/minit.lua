#!/usr/bin/env -S nvim -l

--- Minimal test runner for courier.nvim, modeled after folke/snacks.nvim.
---
---   nvim -l tests/minit.lua        -- or: make test
---   nvim -l tests/minit.lua tests/test_parse.lua   -- single file
---
--- mini.nvim is used as the runner.  If it is not already on the runtimepath
--- (packdir, lazy.nvim, `$MINI_PATH`, ...) it is cloned into `.tests/deps/`
--- so a fresh checkout or CI run needs no manual setup.

local this_file = debug.getinfo(1, 'S').source:sub(2)
local root = vim.fs.normalize(vim.fn.fnamemodify(this_file, ':p:h:h'))
local deps = root .. '/.tests/deps'

local function is_mini(path)
  return path ~= nil and path ~= '' and vim.fn.filereadable(path .. '/lua/mini/test.lua') == 1
end

--- Locate an existing mini.nvim: explicit env var, previous clone, then any
--- runtimepath entry that already ships it.
local function find_mini()
  local candidates = {}

  if vim.env.MINI_PATH then table.insert(candidates, vim.env.MINI_PATH) end
  table.insert(candidates, deps .. '/mini.nvim')

  for _, path in ipairs(vim.api.nvim_get_runtime_file('lua/mini/test.lua', true)) do
    table.insert(candidates, vim.fn.fnamemodify(path, ':h:h:h'))
  end

  for _, path in ipairs(candidates) do
    if is_mini(path) then return path end
  end
end

local mini = find_mini()
if not mini then
  vim.fn.mkdir(deps, 'p')
  mini = deps .. '/mini.nvim'
  local out = vim.fn.system({ 'git', 'clone', '--depth=1', 'https://github.com/echasnovski/mini.nvim', mini })
  if vim.v.shell_error ~= 0 then error('could not clone mini.nvim (set $MINI_PATH to a local checkout):\n' .. out) end
end

vim.opt.runtimepath:prepend(root)
vim.opt.runtimepath:append(mini)

local MiniTest = require('mini.test')
MiniTest.setup()

-- Passing options explicitly also tells mini.test not to source
-- `scripts/minitest.lua` from the repo (which does not exist here).
MiniTest.run({
  collect = {
    find_files = function() return vim.fn.globpath(root .. '/tests', '**/test_*.lua', true, true) end,
  },
})
