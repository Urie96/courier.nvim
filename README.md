# courier.nvim

Write a request in a file, deliver it, watch the response land in a side window.

A request is a block of text: a target line, optional `Key: Value` metadata,
and an optional body.  Each block becomes exactly one command.

- `GET`/`POST`/... → sent through `curl`
- `CMD <executable>` → any executable at all, body goes to stdin

Nothing about the format is HTTP-specific, which is why the plugin is not
called `http.nvim` — but HTTP is what you will use it for most of the time.

## Request format

```http
@base = https://example.com      # file level variables, shared by all blocks

###
GET {{base}}/users
Accept: application/json

###
POST {{base}}/users
Content-Type: application/json

{"name": "courier"}

###
CMD bash
ARG: -c
ARG: redis-cli GET some:key
ENV: LANG=C.UTF-8
```

| Part | Meaning |
| --- | --- |
| `###` | Block separator. A block runs until the next separator. |
| first line | Exactly two whitespace-separated parts (`GET <url>`, `CMD <exe>`). |
| `Key: Value` | Metadata. Repeat a key to send several values; the order is kept. |
| blank line | Separates header from body. Everything after it is the body. |
| `# comment` | Ignored in the header. |
| `@name = value` | Variable declaration. Values are literal, `'single'` or `"double"` quoted. |
| `{{name}}` | Variable expansion, in header, metadata and body. Falls back to `$ENV`, warns when unresolved. |

`CMD` metadata keys:

- `ARG: value` — appended as one command line argument (repeatable, order kept)
- `ENV: KEY=value` — extra environment variable for the child process
- anything else is reported and ignored

## API

```lua
require('courier').run_current()          -- deliver the block under the cursor
require('courier').inspect_current()      -- show the generated command in a float
require('courier').inspect_in_response()  -- ... in the response window instead
```

In `courier` buffers, `<CR>` runs the block and `<leader>i` inspects it;
`:CourierRun` / `:CourierInspect` do the same.

The response is shown in a vertical split as filetype `courier_response`, with
the status line, headers and body laid out like a response block.

### Custom request builders

`setup()` takes a builder; returning `nil` falls back to the built-in one
(`CMD` → `cmd` builder, everything else → `curl` builder).

```lua
require('courier').setup {
  build_request_command = function(first_line, metadata, body)
    -- first_line: string                        first line of the request
    -- metadata:   table<string, list<string>>   metadata key -> values
    -- body:       string                        body ('' when absent)
    --
    -- return command   string[]   argv for vim.system
    -- return parse_fn  function   parse_fn(stdout) -> first_line, metadata, body
    -- return exec_opts table|nil  { stdin = string, env = table }
  end,
}
```

## Installation

```lua
-- lazy.nvim
{
  'urie96/courier.nvim',
  ft = { 'courier', 'courier_response' },
  opts = {},
}
```

Highlighting reuses the `http` tree-sitter parser from nvim-treesitter. It is
optional: without it you just get plain syntax.

## Development

```sh
make test   # nvim -l tests/minit.lua   (mini.test; clones mini.nvim on first run)
make fmt    # stylua
make lint   # stylua --check
```

Layout:

```
ftplugin/            buffer local keymaps and commands
ftdetect/            *.courier -> filetype courier
lua/courier/init.lua public API, windows, running
lua/courier/parse.lua request block parsing (pure, unit tested)
lua/courier/curl.lua default HTTP builder + response parser
lua/courier/cmd.lua  default CMD builder
tests/               mini.test suites
```
