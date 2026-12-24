---@type vim.lsp.Config
return {
  cmd = function(dispatchers, config)
    return require('dumb_ls.server').create(dispatchers, config)
  end,
  root_markers = { '.git' },
  workspace_required = false,
}
