# QuotaOrbit · 桌面额度仪表

在 Mac 桌面上查看 Codex、Antigravity 和 Gemini App 还剩多少额度、什么时候重置。每个圆环显示一个额度周期的**剩余百分比**。卡片每 5 分钟刷新一次，也可以点右上角立即刷新。

![QuotaOrbit 桌面卡片，依次显示 Codex、Antigravity 和 Gemini App 三栏](docs/preview.png)

*预览图使用模拟数据。*

## 三栏分别看什么

| 服务 | 显示内容 | 数据从哪里来 |
| --- | --- | --- |
| Codex | 账号返回的共享或独立额度池、周期和重置时间。点圆环可看详情。 | 本机已登录的 Codex 客户端或 CLI |
| Antigravity | 按模型组显示额度。用左右箭头在「5 小时」和「每周」之间切换。 | Google 官方 Antigravity CLI 的 `/usage` 命令 |
| Gemini App | 两只蓝环分别显示 Gemini App 的 5 小时和每周额度。 | Google 官方 Gemini Mac 应用的「用量限额」窗口 |

**Antigravity 里的 Gemini 模型组与 Gemini App 各有自己的额度。** 两栏独立读取，即使其中一个已经用完，另一个仍可能有余额。点任一圆环可看该项的数据时间。读取失败时，有可用缓存的项目会标记为「上次记录」。

## 在自己的 Mac 上安装

1. [下载源码 ZIP](https://github.com/tangtanghaoran94/quota-orbit/archive/refs/heads/main.zip)，解压后打开包含 `安装.command` 的文件夹。
2. 双击 **安装.command**。如果还没有 Apple 命令行工具，先在终端运行 `xcode-select --install`，等系统安装完成再双击。安装脚本在本机编译应用，无需 `sudo`。
3. 看到「已安装并启动」后，回到桌面左下角找卡片。应用保存在 `~/Applications/额度仪表.app`，以后登录当前 Mac 账号时会自动启动。

应用面向 macOS 14 及以上版本，已在 Apple 芯片、macOS 26.5 上验证构建。请选择自己使用的服务进行配置，其余栏位可以留空。

### 接入自己的账号

- **Codex**　在 Codex 客户端或 Codex CLI 中登录自己的 ChatGPT 账号。卡片优先查找桌面客户端内置的 CLI，也会在常见安装目录和安装时识别的命令路径中查找 `codex`。[Codex CLI 文档](https://learn.chatgpt.com/docs/codex/cli)
- **Antigravity**　安装 Google 官方 CLI `agy`（1.1.11 或以上），用与 Antigravity 相同的账号登录。终端运行 `agy -p /usage --output-format json` 可以核对读数。[Google 安装指南](https://antigravity.google/docs/cli/tutorial/)
- **Gemini App**　安装并登录 Google 官方 Gemini Mac 应用，在卡片上点蓝色「同步」，按提示到「系统设置 → 隐私与安全性 → 辅助功能」允许**额度仪表**读取用量窗口。该窗口可以保持最小化，关闭后再点「同步」即可重新连接。也可以到官方网页核对同一账号的读数。[Gemini 用量面板](https://gemini.google.com/usage) · [Google 用量说明](https://support.google.com/gemini/answer/16275805?hl=zh-Hans)

## 使用与本地数据

- **位置**　点小锁解锁，拖动标题后再锁定。右键可选屏幕四角或对齐卡片格点。卡片用 AppKit 桌面窗口实现，桌面图标仍可能排到同一区域。
- **权限**　辅助功能权限用于访问 Gemini App 的原生用量窗口。Codex 和 Antigravity 分别通过各自已登录的客户端读取额度。
- **缓存**　最近的额度、模型名称和读取时间保存在当前用户的 `~/Library/Caches/local.quota-orbit.desktop/`。源码包内只有程序、说明与示例，没有任何账号的登录信息。

## 源码与验证

| 目录 | 内容 |
| --- | --- |
| `Sources/` | Swift / AppKit 窗口、圆环界面、位置锁定、刷新调度和 Gemini 原生读取器 |
| `Readers/` | Codex、Antigravity 的 Python 读取器，仅使用标准库 |
| `tools/`、`Resources/` | 安装脚本、图标生成器、应用配置 |
| `tests/` | Antigravity 额度解析和显示顺序的测试 |

在仓库根目录运行：

```sh
/bin/zsh build.zsh
PYTHONPATH=Readers /usr/bin/python3 -B -m unittest discover -s tests
```

构建产物是 `build/额度仪表.app`。安装器发现同名应用或登录启动项时会停止，避免覆盖已有安装和授权。

## 卸载

先在终端运行 `launchctl bootout "gui/$(id -u)/local.quota-orbit.desktop"` 停止卡片。在访达按 **⌘⇧G**，分别找到 `~/Library/LaunchAgents/local.quota-orbit.desktop.plist` 和 `~/Applications/额度仪表.app`，移到废纸篓。如果也要清除历史读数，可一并移除上面的缓存目录。
