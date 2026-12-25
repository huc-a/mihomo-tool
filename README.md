# Mihomo 住宅组合工具

Windows 本地 Mihomo 配置管理工具，使用 PowerShell 5.1 和 WinForms。可将节点与住宅代理转换为 Mihomo 配置、管理监听端口，并检查、启动和停止 Mihomo。

## 使用

1. 将 `mihomo-tool.ps1`、`Start-Mihomo.bat` 和 Mihomo 的 `mihomo.exe` 放在同一文件夹。
2. 将自己的节点配置保存为同目录下的 `config.yaml`，或启动工具后通过界面导入/录入。
3. 双击 `Start-Mihomo.bat` 启动工具。配置和运行数据只保存在本机目录。

工具会在同目录读写 `config.yaml`、`tool-data.json` 和日志文件。这些文件可能包含代理地址、账号、密码或本机信息，请勿公开分享。

## 仓库内容

仓库只包含工具源码、启动脚本和文档。Mihomo 可执行文件需要从 Mihomo 官方发布页单独获取；本仓库不包含该二进制文件或个人代理配置。

支持 Windows PowerShell 5.1；界面依赖 Windows Forms。
