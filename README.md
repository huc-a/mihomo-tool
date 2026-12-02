# mihomo-tool

Mihomo 住宅组合工具（Windows 本地版），PowerShell 5.1 + WinForms，无头启动，无需安装。

把高速节点和住宅代理组合成 Mihomo 配置，一键启动、测出口。

## 功能

- 第 1 页：节点链接转换，支持 vmess / vless / trojan / ss / hysteria2 / tuic，添加时可自定义名字
- 第 2 页：代理链接转换，支持 `socks5://`、`http://`、裸 `host:port:user:pass`，添加时可自定义名字
- 第 3 页：组合或单独端口
  - 组合：高速节点 → 住宅 IP，`dialer-proxy` 串联，监听端口自动分配（从 11801 起）
  - 仅高速节点单独一个端口、仅住宅 IP 单独一个端口，不用组合也行
  - 端口可修改、可重命名出口代理名、可多选批量删除；端口重复会自动修复到下一个空闲端口
  - 列表和节点名都支持重命名，组合引用会同步更新
- 第 4 页：检查配置（`mihomo -t`）、启动 / 停止 Mihomo、测选中端口的出口

## 用法

1. 把 `mihomo-tool.ps1` 和 `mihomo.exe` 放到同一个文件夹，例如 `D:\Tool\mihomo\`
2. 双击运行 `mihomo-tool.ps1`（或用 PowerShell 启动），全程无黑窗
3. 工具启动时默认自动读取同文件夹的 `config.yaml`；列表有任何改动都会自动写回这个文件，不用点保存
4. 在第 4 页点「启动 Mihomo」手动启动 Mihomo，工具打开时不会自动启动它

## 注意

- 只认 `config.yaml`，不用加载、不用填文件名，没有预览 / 保存 / 复制按钮
- 配置、日志（`tool-log.txt`）、数据（`tool-data.json`）都在工具同文件夹
- 脚本里不含任何账号、密码、节点链接或订阅地址，你自己的节点和代理只填在本地，不会进仓库
- 仅在 Windows 上验证过，Linux / macOS 不适用
