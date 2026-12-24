# dumb-ls.nvim

> **Notice: AI slop**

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

## Installation

With lazy.nvim:

```lua
{
  "Zevan770/dumb-ls.nvim",
  lazy = false,
  config = function()
    vim.lsp.enable("dumb_ls")
  end,
}
```

## Usage

Standard LSP methods are used, so existing mappings and pickers work. See `:help lsp-defaults`.

Or use `:FzfLua lsp_definitions` / `:FzfLua lsp_references`, etc.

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

## Limitations

- Only ripgrep is supported.
- Results are standard separate `definition` / `references` lists; there is no combined any-jump results window, preview pane, or visual-selection keyword lookup.
- Searches run against files on disk, so unsaved buffer contents are not searched by ripgrep.
- A rule's keyword location is the first literal occurrence of the keyword inside the matching span.

## development

See [./DEV.md](./DEV.md).
