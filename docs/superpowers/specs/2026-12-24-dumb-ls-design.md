# dumb-ls.nvim 设计文档

日期：2026-12-24

## 目标

把 any-jump.vim 的“按语言正则查找定义 + 按词边界查找引用”的能力移植为 Neovim in-process LSP，仅支持 ripgrep，使用 `mini.test` 测试，并与 dumb-jump 的规则保持可同步更新。

参照：

- any-jump.vim 及其 `generator/`：从 dumb-jump.el 提取规则，并对 `JJJ`、`\j` 做转换
- filepaths_ls.nvim：Lua in-process LSP 的 `cmd` 工厂写法
- dumb-jump.el：规则源、语言扩展名、注释、rg 类型、别名以及规则自带的 `:tests` / `:not`

## 非目标

- 不实现标准 LSP 之外的自定义请求/命令
- 不做文档内容同步（`textDocumentSync = None`）
- 不支持 ripgrep 以外的搜索引擎
- 不实现可视化/选择器 UI，结果由 LSP 客户端处理
- 不额外暴露大量行为开关

## 架构与文件

```text
dumb-ls.nvim/
├── lsp/dumb_ls.lua                  # vim.lsp.Config，cmd 工厂返回 in-process RPC server
├── lua/dumb_ls/
│   ├── server.lua                   # LSP 路由、生命周期、取消
│   ├── search.lua                   # 关键词提取、语言解析、definition/references
│   ├── rg.lua                       # vim.system + rg --json 异步封装与解析
│   ├── rules.lua                    # 规则查询、JJJ 填充、PCRE 转义、映射查询
│   └── lang_map.lua                 # 生成物（入库）
├── scripts/
│   ├── update-lang-map.lua          # 下载/读取 dumb-jump.el → 生成 lang_map.lua
│   └── test.sh                      # 准备 mini.nvim 并运行 headless 测试
├── tests/
│   ├── minimal_init.lua
│   ├── helpers.lua
│   ├── test_parse.lua
│   ├── test_regex.lua
│   └── test_server.lua
├── README.md
└── .gitignore
```

## LSP 能力与语义

### 初始化

- `textDocumentSync = TextDocumentSyncKind.None`
- `definitionProvider = true`
- `referencesProvider = true`
- `serverInfo = { name = "dumb_ls", version = "0.1.0" }`

请求处理时直接读取 Neovim 中对应 URI 的 buffer。

### 关键词提取

- URI 对应 buffer 的行，将 LSP UTF-16 `character` 转为字节列。
- 在 `nvim_buf_call` 下按该 buffer 的 `iskeyword` 取光标所在 `<cword>` 等价词，取不到时退回 `[%w_]+`。
- 关键词为空返回 `{}`。

### 语言解析

1. 按文件名后缀查生成的 `extensions` 表（只保留 dumb-jump 中唯一映射的扩展名，长后缀优先）。
2. 按 LSP `languageId` 查别名表（dumb-jump 别名 + `c→cpp`、`javascriptreact→javascript`、`typescriptreact→typescript` 等）。
3. dumb-jump 的 `c++` 在生成期统一改名为 `cpp`。

### textDocument/definition

- 无语言或该语言无规则：返回 `{}`。
- 对每条规则用 PCRE 转义后的关键词替换 `JJJ`（`\j` 生成期已替换为 `($|[^a-zA-Z0-9?*-])`），每条包一层 `(...)` 后用 `|` 连接。
- 文件过滤与 dumb-jump 一致：有 `rgtype` 用 `-t <type>`，否则用该语言扩展名 glob。
- 基础命令：

  ```text
  rg [rg_prefix...] --json --color never --no-heading --line-number -U --pcre2
     -g '!*.tmp' -g '!*.temp' [rg_append...] -- <pattern> <roots...>
  ```

- 解析 JSON match 事件，由 `absolute_offset`、`lines`、`submatches` 以及在匹配文本中定位关键词的位置，换算为 UTF-16 `Location` range；支持多行匹配。
- 过滤注释行：按结果文件所属语言的注释前缀判断行首；未知语言回退当前语言。
- 去重；当前文件结果优先，其余按 path/line 排序；返回 `Location[]`。

### textDocument/references

- 任意文件类型可用。
- 用 `rg -F -w <keyword>` 全工作区搜索，沿用基础参数、临时文件忽略、VCS ignore 和注释过滤。
- `context.includeDeclaration == false` 时排除 definition 搜索得到的声明位置；字段缺省视为 `true`。
- 返回 `Location[]`。

### 工作区根

- 使用 initialize 的 `workspaceFolders` / `rootUri`，多根时逐个搜索并合并。
- 缺失时回退 `config.root_dir`，再回退 cwd。

### Settings

仅提供两个字符串数组：

```lua
vim.lsp.config("dumb_ls", {
  settings = {
    rg_prefix = { "--hidden" },    -- 放在 rg 之后、内置参数之前
    rg_append = { "--no-ignore" }, -- 放在内置参数之后、`--`/pattern 之前
  },
})
```

固定行为（对齐 any-jump 默认配置）：

- 定义按当前语言的文件类型过滤
- 引用搜索所有文件类型
- 移除匹配到注释行的结果
- 忽略 `*.tmp`、`*.temp`
- 遵循 VCS ignore（不默认加 `--no-ignore-vcs`）

`workspace/didChangeConfiguration` 时更新 settings。

## 规则同步与生成器

`scripts/update-lang-map.lua` 用 `nvim -l` 运行：

- 默认下载 `https://raw.githubusercontent.com/jacktasia/dumb-jump/master/dumb-jump.el`
- `--file <path>` 读取本地文件
- `--check` 仅比较并报告是否过期，不写入，非一致退出非 0
- 内置精简 S-expression reader，支持注释、`'` 引用、字符串转义、嵌套列表、关键字与符号；从 dumb-jump.el 提取：
  - `dumb-jump-find-rules`：仅保留 `:supports` 含 `"rg"` 的规则，保留 `:language`、`:type`、`:regex`、`:tests`、`:not`
  - `dumb-jump-language-file-exts`：无歧义扩展名→语言、语言 rgtype 列表
  - `dumb-jump-language-comments`：语言注释前缀列表
  - `dumb-jump-language-aliases-alist`：语言别名
- 规则变换：`\j` → `($|[^a-zA-Z0-9?*-])`，`JJJ` 保留为占位符；`c++` → `cpp`
- 生成 `lang_map.lua` 含 `source = { url, sha256 }`，确定性排序、无时间戳
- `:tests` / `:not` 一并写入生成物供测试使用

## 错误处理与并发

- 每个请求通过异步 `vim.system` 启动 rg；维护活跃请求表
- `$/cancelRequest` 终止进程并回调错误 `{ code = -32800, message = "Request cancelled" }`
- rg 退出码 1 视为正常空结果；退出码 2、启动失败或 rg 不存在时返回 LSP 错误 `-32603` 并带 stderr 摘要
- 跳过非 `match` 事件与坏 JSON 行
- `shutdown` / `exit` / `terminate` 清理子进程并调用 `dispatchers.on_exit`

## 测试（mini.test）

`scripts/test.sh` 查找 mini.nvim（`$MINI_NVIM` 或已有本地路径，缺失时浅克隆到 `.deps/mini.nvim`），使用 `nvim --headless -u tests/minimal_init.lua` 运行 `MiniTest.run()`。

1. `test_parse.lua`：S-expr reader 单测；小型 fixture 验证生成转换；`--check` 行为测试。
2. `test_regex.lua`：读取生成物，对每条 rg 规则运行真实 `rg --pcre2 -U`，验证全部 `tests` 命中、`not` 不命中。
3. `test_server.lua`：临时工作区中启动真实 in-process LSP 客户端，覆盖：
   - definition：单/多结果、当前文件优先、语言过滤、注释排除、`*.tmp` 忽略、多行规则、不支持语言、空关键词
   - references：词边界、includeDeclaration 真/假、无语言文件、注释排除
   - settings：`rg_prefix`、`rg_append`
   - 错误：rg 不存在返回错误；取消请求清理进程
   - 关键词提取：UTF-16 位置、标点与 `iskeyword` 边界

默认测试不依赖网络。

## Neovim 配置接入

- 新增 `~/.config/nvim/lua/plugins/lsp/dumb-ls.lua`：本地 lazy 插件 spec 指向本目录，启用 `vim.lsp.enable("dumb_ls")`，提供最小 settings 示例
- 移除/停用 `~/.config/nvim/lua/plugins/lsp/any-jump.lua`
- 现有键位无需新增：fzf-lua `gd`、`<Leader>lR` 与 `gR` 自动走 `dumb_ls`
