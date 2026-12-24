#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

find_mini() {
  if [[ -n "${MINI_NVIM:-}" && -f "$MINI_NVIM/lua/mini/test.lua" ]]; then
    echo "$MINI_NVIM"
    return
  fi
  local p
  for p in \
    ".deps/mini.nvim" \
    "$HOME/.local/share/nvim_mini/site/pack/deps/start/mini.nvim" \
    "$HOME/.local/share/nvim/lazy/mini.nvim"; do
    if [[ -f "$p/lua/mini/test.lua" ]]; then
      echo "$p"
      return
    fi
  done
  mkdir -p .deps
  git clone --depth 1 https://github.com/nvim-mini/mini.nvim .deps/mini.nvim >/dev/null 2>&1
  echo ".deps/mini.nvim"
}

export MINI_NVIM="$(find_mini)"

if [[ $# -gt 0 ]]; then
  run="MiniTest.run_file('$1')"
else
  run="MiniTest.run()"
fi
lua_cmd="local ok, err = pcall(function() require('mini.test').setup(); $run end); if not ok then io.stderr:write(tostring(err)); vim.cmd('cquit 1') end"

exec timeout 300 nvim --headless -u tests/minimal_init.lua -c "lua $lua_cmd" < /dev/null
