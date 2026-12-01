-- courier.nvim — filetype detection
vim.filetype.add {
  extension = {
    courier = 'courier',
    -- Legacy extension, from when the plugin was called rpc.nvim.  Drop this
    -- line once your request files are renamed to *.courier.
    rpc = 'courier',
  },
}
