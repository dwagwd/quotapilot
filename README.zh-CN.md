# Coderation

[English](README.md) · [繁體中文](README.zh-TW.md) · **简体中文** · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md)

<p align="center"><img src="assets/social-preview.png" width="720" alt="Coderation：在碰到上限之前，先知道 Codex 与 Claude Code 的额度。卡片显示每个 agent 的剩余额度与重置倒数。"></p>

> **还在使用 0.11.0 之前的版本（QuotaPilot）吗？** 请现在更新：此仓库已于 2026-12-23 改名，旧版收不到更新。如果应用没有显示更新，请[下载最新版本](https://github.com/dwagwd/coderation/releases/latest)；macOS 请运行 `brew update && brew upgrade dwagwd/quotapilot/quotapilot`。然后退出并重新打开应用。如果是从源代码构建的，请获取新的源代码并重新构建。

[![最新版本](https://img.shields.io/github/v/tag/dwagwd/coderation?label=version)](https://github.com/dwagwd/coderation/releases/latest) [![许可证：MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) ![免费开源](https://img.shields.io/badge/free-open%20source-brightgreen) ![macOS · Windows · Linux](https://img.shields.io/badge/platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux-lightgrey) [![Stars](https://img.shields.io/github/stars/dwagwd/coderation?style=social)](https://github.com/dwagwd/coderation/stargazers)

**知道 Codex 与 Claude Code 还剩多少额度、什么时候重置、接下来该用哪一个。** 免费开源：原生 macOS 菜单栏小卡片、Windows 任务栏 App，以及可在 macOS、Linux、Windows 使用的 `quotapilot` 命令。不需要账号，没有遥测。

- **所有上限一眼看完。** Codex 与 Claude Code 的 5 小时与每周额度，显示剩余百分比与重置倒计时；也可加入 Antigravity、Cursor Teams、Gemini CLI、Grok CLI。
- **速度预测与提醒。** 每小时消耗速度、重置时会剩多少、快用完前先提醒，额度重置的那一刻也会通知。
- **按模型分配预算。** 看共享的 Codex 额度被每个模型用了多少，大约还能再跑几轮（[0.10.0 新功能](CHANGELOG.md)）。
- **切换到还有额度的 agent。** 路由功能会指出哪个 agent 还有额度，你或你的脚本都能用（`quotapilot route review`）。
- **Pilot 小伙伴。** 一架纸飞机，心情跟着你的额度变化，额度重置时还会给你一张分享卡片。
- **默认保护隐私。** 只在本机读取用量，从不读取或发送你的登录凭证。可选的匿名分享会先让你看到要发送的内容，再让你和社区比较速度与方案。

<img src="assets/screenshot-card.png" width="380" alt="Coderation 卡片：Claude 与 Codex 额度、token 速度与重置倒数">

## 快速开始

macOS 与 Linux：

```sh
curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh
```

Windows（PowerShell，不需要管理员权限）：

```powershell
irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1 | iex
```

然后运行 `quotapilot status`。在 macOS 上，`quotapilot open --link` 会启动菜单栏 App；Windows 安装完成后会自动启动任务栏 App。想用 Homebrew，或想先知道脚本做了什么？请看[安装细节](#安装细节)。

<!-- sponsor:start --><!-- sponsor:end -->

**[AI Quota Watch](https://aiquotawatch.pages.dev/zh-hans/)** 是本项目的网站：ChatGPT、Claude、Gemini、Grok 的方案额度、重置记录与社区实测速度，每个数字都附来源（[网站源代码](site/)）。

[完整功能](docs/features.md) · [隐私](PRIVACY.md) · [参与贡献](CONTRIBUTING.md) · [MIT 许可证](LICENSE)

非官方社区项目，与 OpenAI、Anthropic、Google、Cursor 无隶属或背书关系。产品名称属于各自的所有者。

## 和其他工具比较

也有其他好用的工具在监控 AI coding 的用量。以下依据各项目 2026-12-15 的 README，简短、中立地说明哪个适合你。如果内容过时，欢迎开 issue 告诉我们。

| 工具 | 是什么 | 平台 | 适合的情况 |
|---|---|---|---|
| **Coderation** | 读取 Codex 与 Claude Code 实时方案上限的菜单栏小卡片、任务栏 App 与 CLI | macOS、Windows、Linux | 你会在 Codex 和 Claude Code 之间切换，想在同一处看到上限、预测与“下一个用谁”的建议 |
| [CodexBar](https://github.com/steipete/CodexBar) | 支持非常多 AI coding 服务上限的菜单栏 App | macOS、Linux 桌面 | 你想在一个菜单栏看到尽可能多的服务 |
| [ccusage](https://github.com/ccusage/ccusage) | 从 Claude Code、Codex 等 agent CLI 的本地日志生成报表的命令行工具 | 有 Node.js 的系统 | 你想在终端里看按日、月或会话的 token 与花费报表 |
| [Claude Code Usage Monitor](https://github.com/Maciek-roboblog/Claude-Code-Usage-Monitor) | 带预测的 Claude Code token 用量实时终端仪表板 | 有 Python 的系统 | 你只用 Claude Code，喜欢全屏终端界面 |

## 常见问题

**免费吗？** 是。MIT 许可证，没有付费版本，也不需要账号。

**需要我的 Claude 或 ChatGPT 登录吗？** 不需要。Codex 额度来自你自己的 Codex CLI，Claude 额度来自 Claude Code 的状态栏。Coderation 从不读取或发送任何订阅的登录凭证。

**会消耗我的额度吗？** 不会。它只读取用量；只有在你开启自动续跑时才会启动模型回合。

**会有数据离开我的电脑吗？** 除非你开启匿名分享，否则不会。分享默认关闭，而且会先让你看到要发送的内容。[隐私](PRIVACY.md)

**支持哪些语言？** App 有十种界面语言，包括英文、中文、日文、韩文、西班牙文、法文与德文。

**怎么卸载？** 每个平台都有完整的卸载方式，请看[卸载](#卸载)。

## 安装细节

两个脚本都会通过 `api.github.com` 查询最新版本号（若被限流，则改用 `github.com/dwagwd/quotapilot/releases/latest` 的重定向）。在 Windows 和 Linux 上，它们只会从 `github.com/dwagwd/quotapilot/releases/download/` 下载文件，并用该版本的 `SHA256SUMS.txt` 检查文件的 SHA-256；不符就什么都不安装。Windows 会为当前用户运行 `QuotaPilot-Setup-x64.exe`（不需要管理员权限）；Linux 会把 `quotapilot` 命令放进 `~/.local/bin`（压缩包里含有普通文件以外的内容时会被拒绝）。在 macOS 上，脚本只是运行 Homebrew：安装由 Homebrew 完成，它检查的是 formula 中记录的 bottle 自身的 SHA-256，而不是 `SHA256SUMS.txt`（没有 Homebrew 时，只会输出那一行 `brew` 命令然后停止）。想先看脚本内容：[install.sh](install.sh)、[install.ps1](install.ps1)。要再次移除 Coderation：`curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh -s -- --uninstall`（macOS、Linux）或 `& ([scriptblock]::Create((irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1))) -Uninstall`（Windows）。

**macOS 使用 Homebrew**（macOS 的一行命令实际运行的就是这些）：

```sh
brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation
brew install dwagwd/quotapilot/quotapilot
quotapilot open --link
```

**改名前就已安装？** 请跳过 `brew tap` 那一行：Homebrew 不允许用新地址重复添加同一个 tap，原有的 tap 可以继续使用。更新请运行 `brew update && brew upgrade dwagwd/quotapilot/quotapilot`。

**改名前就已安装？** 请跳过 `brew tap` 那一行：Homebrew 不允许用新地址重复添加同一个 tap，原有的 tap 可以继续使用。更新请运行 `brew update && brew upgrade dwagwd/quotapilot/quotapilot`。

Apple Silicon 且 macOS 15 以上的 Mac，Homebrew 会直接安装预编译的软件包，几秒完成。其他 Mac 会从源代码编译（约两分钟，需要 Xcode Command Line Tools）。`quotapilot open --link` 会启动菜单栏 App，并在 `~/Applications` 创建链接，让 App 出现在该文件夹（Finder 会显示它的文件名 QuotaPilot）。之后用 `brew upgrade quotapilot` 更新，也可以在 App 的「设置 → 一般 → 更新」或用命令 `quotapilot update check` 检查（`quotapilot config update-channel latest` 会一并提供预发行版）。Windows 安装程序版的托盘可用「立即更新」自行更新。Linux 与 Windows：[获取命令行工具](#cli)。

## 为什么用 Coderation

- **原生、轻量。** 使用 AppKit 与 Swift，没有浏览器运行环境。本机一分钟的测量约使用 27 MiB 内存、单核 0.05% CPU（[测量方式](docs/validation.md#resource-measurement)）。
- **先问再做。** 第一次启动会先询问，才修改其他 agent 的设置文件。Codex 额度两者都不需要，而且 Coderation 绝不读取或发送你的 Claude 登录或 token（也不碰任何其他订阅登录 token）。
- **没有你的同意，数据不会离开你的 Mac。** 没有遥测。匿名分享默认关闭，发送前会显示完整内容，之后可以删除。[隐私说明](PRIVACY.md)
- **不会花掉你的额度。** 只读取用量，不会自行启动模型对话（除非你打开自动续跑），也不会兑换重置额度。

### 为什么不自己生成一个小工具？

现在用 AI 助手讲几句话就能做出额度小工具。Coderation 是有人维护的开源选择：

- **macOS 原生。** 使用 AppKit 与 Swift 原生开发，不是网页壳；另有可在 macOS、Linux、Windows 使用的 `quotapilot` 命令。
- **不用另外注册账号。** 不需要 Coderation 账号或 API 密钥，看 Codex 额度也不需要 Claude 账号。它使用你自己的 Codex CLI 获取 Codex 额度，用 Claude Code 自己的状态栏获取 Claude 额度。Coderation 绝不读取或发送你的 Claude 登录或 token（也不碰任何其他订阅登录 token）。
- **开源，MIT 许可证。** 每一行碰到登录信息的程序都能检查，每次发布都附 SHA-256 校验码。
- **持续可用。** 每次程序更改都在 macOS、Linux x64、Linux ARM64、Windows x64 上跑 CI 测试。
- **为切换 agent 而设计。** Codex 与 Claude Code 并排显示，并用路由器告诉你哪一个还有额度。可选 Antigravity 额度、Gemini CLI／Grok CLI／Cursor Teams 的 token 或花费统计，以及 macOS 与 Linux 上的本机模型（[支持的服务](docs/providers.md)）。

## 各 provider 的数据从哪里来

Coderation 绝不读取或发送你的 Claude 登录或 token（也不碰任何其他订阅登录 token）。下表的每一项，不是留在本机，就是使用 provider 的官方 API 加上你自己选择提供的密钥。

| Provider | 来源 | 什么会离开你的电脑 |
|---|---|---|
| Codex | 官方 Codex app-server（用你自己的 Codex 运行 `codex app-server`），加上本机 session 记录 | Coderation 不发送任何东西：只有你自己的 Codex 会连接到 OpenAI |
| Claude | Claude Code 的状态栏（`rate_limits`），加上本机记录用于 token 估算 | 无 |
| Claude（桌面版，估算） | Claude 桌面版自己的 `plan-usage-history.json`（只读时间戳与两个方案百分比），加上本机 Claude Code 记录；显示为「≈ 估算」，不用于路由或提醒 | 无 |
| Antigravity | 它的状态栏，透过可选的桥接 | 无 |
| Gemini CLI、Grok CLI | 只读本机记录（token 数量） | 无 |
| Cursor | 官方 Team Admin API，使用你的管理员密钥与成员电子邮件（`scripts/cursor-collector.py`，可选） | 密钥只会送到 `api.cursor.com` |
| DeepSeek | 官方余额 API，使用你的密钥（Keychain，或你同意后取自 Claude Code 设置中的密钥） | 密钥只会送到 `api.deepseek.com` |
| OpenAI 与 Anthropic API 用量 | 官方管理用量 API，使用另外的管理员密钥（默认关闭） | 密钥只会送到该 provider 自己的主机 |
| 本机模型 | 你自己的本机服务器（Ollama、LM Studio、llama.cpp、oMLX） | 无 |

## 功能

**看额度**
- Codex 与 Claude Code 每个 5 小时与每周窗口的方案额度、剩余百分比与重置倒数。
- 可选：Antigravity、Cursor Teams 额度与 DeepSeek 余额；Gemini CLI 与 Grok CLI 的 token 用量。[支持的服务](docs/providers.md)
- 可拖动的小卡片，可折叠成小胶囊，有详细、精简、进度条三种样式，最多同时显示五个额度。

**用完之前先知道**
- 每小时消耗几个百分点，以及照目前速度到重置时会用到多少。
- 可选的提醒：用到 90%，或照目前速度会在重置前用完时通知；额度重置时也会通知一次（默认打开，`quotapilot config reset-notify off` 可关闭）。这不会额外发出任何请求，只是比对 Coderation 本来就会读取的数值。
- 可选的自动续跑：窗口重置后接续被中断的 Codex 工作。
- Codex 按模型分配预算：每个模型用了共享 5 小时与每周窗口的多少、还剩多少，大约还能再跑几轮（`quotapilot budget`、统计窗口、任务栏窗口）。这些是估计值，请看[支持的服务](docs/providers.md)。

**用还有额度的那个 agent**
- 额度路由器会为网络搜索、审查、规划与实现选出 Codex 或 Claude，其中一个快用完时自动改用另一个。
- 审查与协调 skill，让一个 agent 负责规划与检查、另一个负责实现。
- `quotapilot route review` 会输出该使用的 agent，方便放进你自己的脚本。

**回头看**
- 24 小时、7 天、30 天的使用统计，列出每个 agent 与模型的 token 总量。
- 本机工作记录与可导出的账号事件记录。

**分享与比较（全部可选）**
- Pilot，一架心情跟着额度变化的纸飞机小伙伴，额度重置时生成 1200 x 630 的分享卡片（`quotapilot companion --share card.png`）。
- `quotapilot compare` 把你的速度与方案额度和社区中位数并列，什么都不发送；`quotapilot share` 会先预览匿名数字，确认后才发送。

共十种界面语言。完整清单见 [docs/features.md](docs/features.md)。

<a id="cli"></a>

## Windows 与 Linux：`quotapilot` 命令行工具

菜单栏 App 只支持 macOS。**Windows 请用 `QuotaPilot-Setup-x64.exe` 安装（或解压缩发布文件后双击 `QuotaPilot.exe`），即可使用托盘图标与额度小卡片**（见 [docs/desktop-tray.md](docs/desktop-tray.md)）；`cli\quotapilot.exe` 是命令行工具。在 **macOS、Linux 与 Windows** 上，`quotapilot` 命令都能显示相同的数据与路由：

```sh
quotapilot status            # 各 agent 的额度、token（24 小时）、各类工作的路由
quotapilot watch             # 在终端中每 60 秒更新一次
quotapilot route review      # 输出 codex 或 claude，或规则指定的 agent（两者都快用完时退出码为 3）
quotapilot stats --hours 168 # 7 天内各 agent 与用途的 token
quotapilot history --since 24h --by task   # 额度消耗、预测与用量归属（记录在本机，见 docs/usage-history.md）
quotapilot budget            # 按模型换算 Codex 额度：各模型已用、剩余、约还能跑几个回合（估算，见 docs/providers.md）
quotapilot config rule web codex           # 也可指定任何检测到的 agent：antigravity、gemini……
quotapilot config mode prefer:antigravity  # 「优先使用某 agent」（需有额度数字的 agent）；也可用 auto、preferCodex、preferClaude
quotapilot status --json     # 给脚本与 skill 使用
quotapilot share             # 可选：预览匿名的速度／额度数字，再分享到 AI Quota Watch
quotapilot compare           # 把你的速度与方案额度跟社区中位数并排比较（不发送任何东西）
quotapilot uninstall         # 列出，再移除 Coderation 创建的一切（设置、开机启动、对其他工具的修改）
```

在 macOS 上，Homebrew formula 会把 `quotapilot` 放进 `PATH`（工具位于 App 内的 `QuotaPilot.app/Contents/Helpers/quotapilot`）。在 Linux 与 Windows 上，请从[最新发布版](https://github.com/dwagwd/coderation/releases/latest)下载你的平台的压缩文件（Linux x64 或 ARM64、Windows x64），并用附带的 `.sha256` 文件验证。在 Windows 上，可运行 `QuotaPilot-Setup-x64.exe`（只为你的用户安装，不需要管理员权限），或把 `quotapilot-windows-x64.zip` 解压缩到单一文件夹并保持其结构：最上层是 `QuotaPilot.exe`（托盘 App）与许可证文件，`quotapilot.exe` 与附带的 DLL 在 `cli\` 内。要从源代码编译，请用 Swift 6.2 或更新版本运行 `swift build -c release --product quotapilot`（可执行文件在 `.build/release/`）。

[代码签名政策](docs/code-signing-policy.md)

要获取 Codex 额度，需要在 `PATH` 上有 Codex CLI。Claude 额度来自 Claude Code 的状态栏（不会读取任何登录或 token；`quotapilot config claude-plan` 已停用，不会有任何作用）。命令行工具在 macOS 上沿用 App 存储的收集选择；`quotapilot config agent-logs off` 会停用本机记录扫描。设置存放于 `~/.local/state/quotapilot/cli-config.json`（Linux）或 `%LOCALAPPDATA%\QuotaPilot\cli-config.json`（Windows）；在 macOS 上则使用 App 的设置。

每次推送都会在 Linux x64、Linux ARM64 与 Windows x64 上做验收检查（可运作、上传、隐私、CPU 与内存）。状态与计划见 [docs/linux-windows.md](docs/linux-windows.md)。

## 构建与安装

需求：macOS 13 以上、Swift 5.9 以上／Xcode Command Line Tools、用于测试与打包的 Python 3，以及已用 ChatGPT 账号登录的 Codex 桌面版或 CLI。核心的 Codex App 是原生的，不需要 Python；可选的 provider 桥接需要 Python 3。

**快速安装：** 使用上方的 Homebrew 命令。在 Apple Silicon 且 macOS 15 以上，会安装预编译的软件包；其他 Mac 则从源代码编译 Coderation。

**从源代码：** 复制仓库：

```sh
git clone https://github.com/dwagwd/coderation.git quotapilot
cd quotapilot
```

然后构建并启动：

```sh
./scripts/check.sh
./scripts/build-install.sh
./scripts/launch.sh
```

App 安装在 `~/Applications/QuotaPilot.app`。再次打开只会显示现有的实例。在「设置」中打开「登录时打开」，即可随 macOS 启动。用菜单栏图标来隐藏／显示、刷新、固定或退出。

按下**齿轮**可设置语言、观测窗口、速率单位、额外额度、RGB 颜色、节能与 provider 导入，然后按「套用」。按卡片标题可选择额度窗口。拖动空白处可移动卡片。把鼠标移到每个速率上，可看到它的来源与实际观测时长。

用菜单栏图标可打开「来源诊断…」、开始或退出 Codex 工作记录、查看工作／事件历史，或导出任一份记录。账号层级的额度与 token 观测，和各工作的消耗是分开的；见[原型说明](docs/task-ledger.md)。

项目内附 Codex 插件清单与启动 skill。见 [Codex 插件设置](docs/plugin.md)。

## 数字代表什么

| 指标 | 来源 | 计算方式与范围 |
|---|---|---|
| 方案额度 | `account/rateLimits/read` | 所选额度窗口内观测到的百分点增加量。显示的方案名称由后端报告。 |
| 账号 token | `account/usage/read` → `summary.lifetimeTokens` | 账号层级报告的累计 token 计数器的观测增加量。这不是各模型的测量值。 |
| 重置倒数 | `resetsAt` | 距离后端提供的重置时间还有多久；倒数到零不代表已假定重置发生。 |

**token 不会用固定倍率换算成额度。** 不同模型与方案消耗额度的方式可能不同。共用的额度桶不会提供各模型的归属，所以小卡片只报告实际的额度桶变化，不会把它标成某一个模型的用量。独立的 Spark 额度桶与主要的共用 Codex 额度桶是分开的。

速率是估计值：差值除以经过的观测时间（包含闲置时间），再换算成所选的显示单位。「每天」是把观测到的速度放大，并不是对未来消耗的承诺。页脚显示你要求的观测窗口，工具提示显示每个指标实际观测的时长。

默认是最近一小时，以每小时显示。暖机需要 5 分钟或所要求窗口中较短者。比要求的窗口短的观测会标注为估计值。延长窗口时不会编造历史样本。计数器可能延迟更新；token 速率为零代表没有报告的增加，并不证明模型完全没有活动。

额度重置、减少、方案更改、账号切换、时钟倒退，或超过 5 分钟的间隔，都会让受影响的观测区段重新开始。token 计数器修正与账号切换同样会让 token 观测重新开始。收集期间最多保留 31 天的样本；停止或离线的安装会保留最后的文件，直到恢复收集或文件被移除。因此被中断的多日 session 不会产生连续多日的速率。

缺少或不支持的 token 数据会显示 `—`，额度则继续运作。只有 API 密钥的账号可能无法使用这些 ChatGPT 用量端点。Codex 的验证由 Codex 自己处理；小卡片绝不读取或复制验证文件，也不会启动模型对话。

## 开发与打包

```sh
./scripts/check.sh     # Swift 测试 + 源代码导出检查
./scripts/build.sh     # 在本机构建／签名，不安装
./scripts/package.sh   # 依架构的 App ZIP + 便携式源代码 ZIP
```

构建默认使用 `~/Library/Caches/QuotaPilot/`。可视需要覆写 `QUOTAPILOT_BUILD_CACHE`、`QUOTAPILOT_TEST_CACHE` 或 `QUOTAPILOT_DIST_DIR`。直接启动原生可执行文件时，可用 `CODEX_USAGE_CODEX_PATH` 指定自定义的 Codex 可执行文件。

构建结果由编译它的机器进行 ad-hoc 签名（设置 `QUOTAPILOT_SIGN_IDENTITY` 可改用你自己的 Developer ID 签名）。目前没有发布已签名的 App。唯一预编译的 macOS 软件包是在 GitHub runner 上构建的 Homebrew bottle；`./scripts/build.sh` 则在本机编译。手动运行的 GitHub Actions 打包流程只会产生供测试用的 ad-hoc 产物。[发布检查清单](docs/releasing.md)

## 本机数据与移除

样本与诊断快照存放于 `~/Library/Application Support/QuotaPilot/`（Linux：`~/.local/state/quotapilot/`，Windows：`%LOCALAPPDATA%\QuotaPilot\`）。在 macOS 上，偏好设置使用 `io.github.dwagwd.quotapilot` defaults domain。请避免把这些文件或未遮蔽的截图上传到公开的 issue。不会安装常驻程序；只有在你打开「登录时打开」时才会有登录项。

## 卸载

每个系统都有完整的卸载，会移除程序、其设置与历史、开机启动项目，以及 Coderation 对其他工具所做的修改（Claude Code 与 Antigravity 的状态栏会还原成你原本的设置，Coderation 产生的 skill 与 Codex `config.toml` 中的 `claude-tools` 项目会被移除；它编辑的每个文件都会先备份，而且只会动 Coderation 自己的项目）。

- **macOS：** 菜单栏图标 > **卸载 Coderation…**。它会列出将移除的项目，再移除，把 App 移到废纸篓并退出。用 Homebrew 安装的？同一个菜单项目会移除设置与连接，并给你最后一步：`brew uninstall dwagwd/quotapilot/quotapilot`。
- **Windows：** 设置 > 应用 > 已安装的应用 > Coderation > 卸载（安装程序版），或托盘菜单的**卸载 Coderation…**。使用 zip 版时，请用托盘菜单或 `quotapilot uninstall`，再删除文件夹。
- **Linux（以及任何系统）：** `quotapilot uninstall`（会先列出并询问；`--yes` 略过询问，`--dry-run` 只列出，`--keep-data` 保留设置与历史，`--json` 供脚本使用）。然后删除 `quotapilot` 可执行文件与托盘文件夹（如果有的话）。退出码：0 完成或无事可做，1 某个步骤失败，2 未确认，3 macOS App 正在运行（请先退出），4 已拒绝。凡是 Coderation 并非自己写入的东西（只是看起来像桥接的状态栏、其他形式的 Codex `claude-tools` 项目、符号链接的 skill）都不会动，只会报告；符号链接的设置文件会在它真正所在的位置编辑。

## 状态

目前版本请看最上方的徽章；更改记录在 [CHANGELOG.md](CHANGELOG.md)。维护者每天都在使用 Codex 与 Claude Code。Antigravity 与 Cursor 桥接是实验性的，只用测试数据验证过。CI 在 macOS 15、Linux x64 与 ARM64、Windows x64 上构建并测试；macOS 13 与 14、Intel Mac 与 Windows on ARM 应该也能运作，但 CI 没有测试。见[验证范围](docs/validation.md)。

如果 Coderation 对你有帮助，给颗星能让更多人找到它。发现问题？[提一个 issue](https://github.com/dwagwd/coderation/issues/new/choose)（App 里也有同样的链接：菜单 → 关于 Coderation → 报告问题…）。欢迎用[想法或意见反馈 issue](https://github.com/dwagwd/coderation/issues/new?template=feature_request.yml) 提出想法、问题与反馈。
