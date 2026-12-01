-- ftplugin for courier response buffers (filetype: courier_response)
--
-- Highlighting reuses the standard tree-sitter http parser, same as request
-- files.  The response layout is:
--
--   HTTP/1.1 200 OK   <- status line (parsed as url)
--   Key: Value        <- metadata headers
--   (blank line)
--   { "json": body }  <- body
--
-- Structurally identical to a request block (just without the ### separator),
-- so the http parser handles it perfectly.
--
-- Only apply to buffers with the exact 'courier_response' filetype
if vim.bo.filetype ~= 'courier_response' then return end

-- Tree-sitter: reuse the standard http parser
local ok_reg = pcall(vim.treesitter.language.register, 'http', 'courier_response')
if ok_reg then pcall(vim.treesitter.start, 0) end

vim.bo.commentstring = '# %s'
vim.bo.buftype = 'nofile'
vim.bo.bufhidden = 'hide'
vim.bo.swapfile = false
vim.bo.buflisted = false
vim.bo.modified = false
vim.wo.foldmethod = 'indent'
vim.wo.foldlevel = 99
