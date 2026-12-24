# dumb-ls.nvim

In-process LSP for Neovim that ports [any-jump.vim](https://github.com/pechorin/any-jump.vim)'s regex-based definition and reference search, powered only by ripgrep and backed by [dumb-jump](https://github.com/jacktasia/dumb-jump)'s language rules.

## Features

- In-process Lua LSP server (`vim.lsp.config` + `cmd` factory); no external server process
- `textDocument/definition`: searches definitions using generated dumb-jump rules for the buffer's language
- `textDocument/references`: word-boundary search across the workspace, any file type
- Async ripgrep execution with request cancellation (`$/cancelRequest`)
- any-jump-compatible defaults:
  - definitions filtered by language file type
  - references across all file types
  - matches on comment lines removed
  - `*.tmp` and `*.temp` ignored
  - VCS ignore rules respected
- Generated rules snapshot checked into the repo, with an updater script and regression tests for every rule

## Requirements

- Neovim 0.11+ (tested on 0.14 nightly)
- ripgrep with PCRE2 support (`rg --version` should list `pcre2`)
- `curl` only if you run the rule updater in download mode
- `mini.test` only for running the test suite

## Installation

With lazy.nvim (local checkout):

```lua
{
  dir = vim.fn.expand("~/.local/share/nvim/lazy/dumb-ls.nvim"),
  name = "dumb-ls.nvim",
  lazy = false,
  config = function()
    vim.lsp.enable("dumb_ls")
  end,
}
```

With `vim.pack` or another plugin manager, make sure the repository root is on `runtimepath`, then call `vim.lsp.enable("dumb_ls")`. The `lsp/dumb_ls.lua` file is discovered automatically from `runtimepath`.

## Usage

Standard LSP methods are used, so existing mappings and pickers work:

```lua
vim.keymap.set("n", "gd", vim.lsp.buf.definition, { desc = "Definition" })
vim.keymap.set("n", "gr", vim.lsp.buf.references, { desc = "References" })
```

or use `:fzf-lua lsp_definitions` / `:fzf-lua lsp_references`, etc.

## Settings

Only two optional string arrays are exposed:

```lua
vim.lsp.config("dumb_ls", {
  settings = {
    rg_prefix = { "--hidden" },    -- inserted immediately after `rg`
    rg_append = { "--no-ignore" }, -- inserted after built-in arguments, before `--`
  },
})
```

`rg_prefix` / `rg_append` are applied to every ripgrep invocation. All other behavior is fixed to match any-jump defaults.

## Behavior details

- `definition` resolves the language from the file extension first (using dumb-jump's extension table), then falls back to the LSP `languageId` / Neovim filetype aliases (`c → cpp`, `javascriptreact → javascript`, `typescriptreact → typescript`, ...).
- Rules are generated from dumb-jump's `:regex` templates for rules supporting `rg`. Placeholders:
  - `JJJ` → escaped keyword under the cursor (PCRE metacharacters escaped)
  - `\j` → dumb-jump's rg symbol boundary `($|[^a-zA-Z0-9?*-])`
  - `c++` language renamed to `cpp`
- File filtering mirrors dumb-jump: `-t <rgtype>` when a language has rg types, otherwise `-g '*.ext'` for its non-typed extensions.
- `references` uses `rg -F -w <keyword>`. When `context.includeDeclaration == false`, locations matching definition rules for the current language are removed.
- Locations are calculated from ripgrep JSON `submatches` / match lines and converted to UTF-16 ranges; multi-line rule matches are supported.
- Keyword extraction follows the buffer's `iskeyword` at the LSP cursor position, reading from the Neovim buffer (including unsaved edits). File content searched by ripgrep is on disk, matching any-jump.
- Workspace roots come from LSP `workspaceFolders` / `rootUri`, falling back to `root_dir` and then the current working directory. Multiple workspace folders are searched and merged.

## Updating dumb-jump rules

The generated table lives at `lua/dumb_ls/lang_map.lua`. Regenerate it with:

```bash
# Download latest dumb-jump.el from GitHub
nvim -l scripts/update-lang-map.lua

# Use a local dumb-jump.el checkout
nvim -l scripts/update-lang-map.lua --file /path/to/dumb-jump.el

# Verify the checked-in file matches upstream without writing
nvim -l scripts/update-lang-map.lua --check
```

The generated file records the source URL and SHA-256. Each rule keeps upstream's `:tests` and `:not` examples, so after syncing run the test suite to verify every rg rule still behaves like dumb-jump.

## Tests

```bash
./scripts/test.sh
./scripts/test.sh tests/test_server.lua   # single file
```

`scripts/test.sh` looks for mini.nvim via `$MINI_NVIM` or common local paths, and clones `nvim-mini/mini.nvim` into `.deps/mini.nvim` if none is available. Tests do not require network access once mini.nvim exists.

Coverage:

- `tests/test_parse.lua` — S-expression parser, generator transforms, `--check`
- `tests/test_regex.lua` — every generated rg rule checked against dumb-jump's `tests` / `not` samples with real `rg --pcre2 -U`
- `tests/test_rules.lua`, `tests/test_keyword.lua` — language resolution, escaping, rg filters, cursor keyword extraction
- `tests/test_positions.lua`, `tests/test_rg.lua` — rg JSON parsing, multiline/UTF-16 position mapping
- `tests/test_search.lua` — definition/references behavior, filters, settings, multi-root
- `tests/test_server.lua` — direct RPC lifecycle (initialize, cancel, errors, exit) and real in-process LSP client integration

## Limitations

- Only ripgrep is supported.
- Results are standard separate `definition` / `references` lists; there is no combined any-jump results window, preview pane, or visual-selection keyword lookup.
- Searches run against files on disk, so unsaved buffer contents are not searched by ripgrep.
- A rule's keyword location is the first literal occurrence of the keyword inside the matching span.
