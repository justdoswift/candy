# Candy

Sweetest 的专用 macOS 桌面客户端，版本 **0.0.1**。原生界面用 [zrowui](https://ui.zrow.dev/)（Blood）绘制，
风格参考 [vercel-labs/tui](https://github.com/vercel-labs/tui)：等宽字符网格、键盘优先、
类终端的只读输出流。

## 集成 sweetest

- `sweetest/` 是 git submodule，钉在 sweetest 0.0.1（提供 `serve --stdio` 协议）。
- `scripts/build-app.sh` 构建两个二进制并组装 `build/Candy.app`：
  - `Contents/MacOS/candy`：客户端
  - `Contents/Resources/bin/sweetest`：内置 agent（版本记录在旁边的 `.sweetest-version`）
- 客户端按 `SWEETEST_BIN` → 内置 `Contents/Resources/bin/sweetest` → PATH 上的 `sweetest` 顺序查找。
- `SWEETEST_BASE_URL` / `SWEETEST_API_KEY` / `SWEETEST_MODEL` 传给内置 sweetest。

## 构建

```sh
git submodule update --init --recursive
bash scripts/build-app.sh      # -> build/Candy.app (0.0.1)
blood check
blood test
```

## 功能

- 左侧会话列表（标题取自首条用户消息）、新建/打开会话
- 单画布等宽输出流：用户行、助手正文、工具调用行与嵌套工具行、工具输出、用量行、错误行
- 底部输入框：Enter 发送、Shift+Enter 换行、Esc 停止、⌘N 新会话
- 没有远程、工作流归档、拆分 pane、真实终端仿真；输出是只读文本流
- 计划见 [docs/PLAN.md](docs/PLAN.md)，变更见 [CHANGELOG.md](CHANGELOG.md)
