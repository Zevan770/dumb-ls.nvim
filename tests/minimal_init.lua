vim.opt.runtimepath:prepend(vim.fn.getcwd())
if vim.env.MINI_NVIM and vim.env.MINI_NVIM ~= '' then
  vim.opt.runtimepath:prepend(vim.env.MINI_NVIM)
end
vim.opt.swapfile = false
vim.opt.shadafile = 'NONE'
