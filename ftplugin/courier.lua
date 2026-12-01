-- ftplugin for courier request files
--
-- Highlighting reuses the standard tree-sitter http parser (tree-sitter-http
-- from nvim-treesitter), because the courier block format is structurally a
-- superset of the .http format:
--
--   ### separator  ~ ### separator
--   GET /url      ~ METHOD url
--   Key: Value    ~ Key: Value
--   blank + body  ~ blank + json
--   {{var}}       ~ {{var}}
--   @name = val   ~ @name = val
--
-- The parser already understands request_separator, header, json_body,
-- variable and variable_declaration.  `CMD <executable>` has no equivalent,
-- so it is parsed as a target_url, which still highlights sensibly.
--
-- Guard: only apply to buffers with the exact 'courier' filetype.  Neovim's
-- :packadd may source mismatched ftplugin files from opt/ plugins.
if vim.bo.filetype ~= 'courier' then return end

vim.bo.buftype = ''
vim.bo.commentstring = '# %s'

-- Tree-sitter: reuse the standard http parser (from nvim-treesitter)
local ok_reg = pcall(vim.treesitter.language.register, 'http', 'courier')
if ok_reg then pcall(vim.treesitter.start, 0) end

-- Keymaps
vim.keymap.set(
  'n',
  '<CR>',
  function() require('courier').run_current() end,
  { buffer = true, silent = true, desc = 'Send request' }
)

vim.keymap.set(
  'n',
  '<leader>i',
  function() require('courier').inspect_current() end,
  { buffer = true, silent = true, desc = 'Inspect request command' }
)

vim.api.nvim_buf_create_user_command(
  0,
  'CourierRun',
  function() require('courier').run_current() end,
  { desc = 'Send request' }
)

vim.api.nvim_buf_create_user_command(
  0,
  'CourierInspect',
  function() require('courier').inspect_current() end,
  { desc = 'Inspect request command' }
)
