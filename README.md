<div align="center">

<img src="TranslateDot/Resources/Brand/TranslateDotIconMaster.png" width="128" alt="TranslateDot 图标" />

# TranslateDot

![macOS](https://img.shields.io/badge/macOS-15.0%2B-black?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![Xcode](https://img.shields.io/badge/Xcode-16%2B-147EFB?logo=xcode&logoColor=white)
![Translation](https://img.shields.io/badge/Translation-Apple%20Translation-blue)
![Privacy](https://img.shields.io/badge/Privacy-Local%20by%20default-success)

**轻量、默认本地的 macOS 划词与截图翻译工具**

在任意应用中选中文本，译文即刻显示在选区旁的悬浮面板中。

简体中文 · [English](README.en.md)

</div>

---

## 目录

- [概述](#概述)
- [功能特性](#功能特性)
  - [取词与翻译](#取词与翻译)
  - [界面与体验](#界面与体验)
- [系统要求](#系统要求)
- [快速开始](#快速开始)
  - [命令行构建与测试](#命令行构建与测试)
- [系统权限说明](#系统权限说明)
- [隐私](#隐私)
- [故障排查](#故障排查)
- [开发](#开发)
- [Roadmap](#roadmap)

## 概述

TranslateDot 是一款原生 macOS 菜单栏应用。它通过 Accessibility API 读取当前应用中的选中文本，调用 Apple Translation framework 在本机完成翻译，并以非激活式悬浮面板呈现结果。默认翻译与 OCR 完全在本机运行；可主动配置本地或 HTTPS 备用翻译服务。

核心链路：**选中文本或框选屏幕区域 → 按快捷键 → 本地识别与翻译 → 悬浮显示**。

## 功能特性

### 取词与翻译

- 全局快捷键 ⌥D（默认值，可在设置中自定义录制）
- 截图翻译快捷键 ⌥S：拖动框选屏幕区域，使用 Apple Vision 在本机 OCR 后自动翻译
- 通过 macOS Accessibility API 读取焦点元素的选中文本与选区范围；系统级焦点不可用时按前台应用回退，并兼容部分将选区暴露在父元素上的控件
- 辅助功能无法直接提供选区时，定向调用原应用的复制命令取词，读取后恢复原剪贴板
- Apple Translation framework 本地翻译，支持系统语言模型的准备与下载流程
- 设置中的“语言模型”页面可查看各语言组合的安装状态、提前下载中英模型，并跳转系统设置管理已下载模型
- 自动识别源语言：中文（含简繁体、粤语）译为英文，其他语言译为简体中文；源语言、默认目标语言与自动反向目标语言均可自定义，语言列表来自当前系统的 Apple Translation
- 翻译窗口顶部的“源语言 → 目标语言”可直接点击切换，选择结果自动保存并在下次翻译时沿用

### 界面与体验

- 菜单栏常驻，不显示 Dock 图标（`LSUIElement`）
- 非激活式 `NSPanel`，支持多显示器、Space 与全屏应用
- 新请求自动取消旧请求，过期结果不会覆盖当前结果
- 翻译窗口默认 640 × 500，可拖拽右下角调整大小并自动记忆
- 原文可直接编辑并重新翻译（支持 ⌘Return），原文与译文均可单独复制
- 顶部“英转中”“中转英”一键按固定方向翻译当前原文，面板获得键盘焦点后可用 ⌘1、⌘2；不会改写设置中的默认语言
- 界面完整支持简体中文与英文，跟随 macOS 应用语言设置

### 阅读、写作和连续操作

- 窗口顶部可切换精简阅读、置顶及最近 20 条会话记录。精简模式折叠原文；输入、错误处理时自动展开。置顶后点击其他应用不会自动隐藏，Esc 或关闭按钮仍可收起。
- 划词取自可编辑字段且支持安全回填时，译文下方会出现“替换原文”。回填前核对原选区；选区变化或宿主不支持时，复制译文供手动粘贴。文档未继续改动时可“撤销回填”，避免覆盖之后的编辑。
- “截图提取文字”仅运行本地 OCR，识别结果复制到剪贴板，并保留在编辑区供继续处理。
- “重译上次区域”复用上次截图的显示器和区域，无需再次框选；上次为提字操作时继续提字。显示器移除或选区超出当前分辨率时提示重新选择，不持续截屏。
- 错误页提供输入、粘贴、截图和备用引擎入口。设置及窗口顶部的“就绪检查”可以复检权限和中英模型；窗口内还显示本次运行的成功、失败、取消和结果耗时统计，不记录原文。

| 默认快捷键 | 功能 |
| --- | --- |
| ⌥D | 划词翻译 |
| ⌥S | 截图翻译 |
| ⌥A | 打开输入翻译 |
| ⌥⇧S | 截图提取文字 |
| ⌥⇧R | 复用上次截图区域 |
| ⌘1 / ⌘2 | 面板内英转中 / 中转英 |
| ⌘⇧C | 面板内复制译文 |
| ⌘P | 面板置顶 / 取消置顶 |
| ⌘⇧M | 切换精简阅读 |
| ⌘⇧Return | 替换原选区（可用时） |
| ⌘⌥Z | 撤销回填（可用时） |

前五项全局快捷键可在设置中自定义；面板内快捷键需要面板拥有键盘焦点。

### 可选备用引擎

在设置的“备用引擎”中启用，填写接口完整地址和已安装/可用的模型名。使用本机 Ollama 时地址为 `http://localhost:11434/v1/chat/completions`；远程服务必须使用 HTTPS。本应用不自动安装 Ollama 或下载模型。

需要密钥的服务可输入 API Key 并保存到钥匙串；本机无认证服务可留空。点击“使用 hello 测试”验证连接。主流程始终优先使用 Apple，本地或远程备用翻译均由用户主动点击触发，不会在后台自动发送原文。

## 系统要求

| 项目 | 要求 |
| --- | --- |
| 操作系统 | macOS 15.0 或更高版本 |
| 开发工具 | 支持 Swift 6 与 macOS 15 SDK 的 Xcode（建议 Xcode 16+） |
| 已验证环境 | Xcode 26.2 / Swift 6.2.3 |
| 架构 | Apple Silicon 与 Intel（标准构建设置，无 Intel 专用逻辑） |

依赖：[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)（≥ 3.1.0，经 Swift Package Manager 管理，Xcode 首次打开时自动解析）。

## 快速开始

1. 使用 Xcode 打开 `TranslateDot.xcodeproj`。
2. 选择 `TranslateDot` scheme 与 `My Mac` 目标。
3. 在 Target → Signing & Capabilities 中选择你的 Development Team。项目有意关闭 App Sandbox，以便直接分发版本访问其他应用的 Accessibility 元素。
4. 点击 Run。应用启动后仅在菜单栏显示字符气泡图标。
5. 在 TextEdit 等应用中选中文本并按 **⌥D**；无法选中的图片、PDF 或视频字幕可按 **⌥S** 框选截图翻译。
6. 首次使用时，按面板提示前往"系统设置 → 隐私与安全性 → 辅助功能"启用 TranslateDot，返回原应用后重新选择文本并再次按 **⌥D**。
7. 首次启动会显示就绪检查，按需启用划词、录屏权限及下载中英模型。模型未安装时先展示下载入口，点击后才出现系统下载界面。

### 命令行构建与测试

```bash
xcodebuild -project TranslateDot.xcodeproj \
  -scheme TranslateDot \
  -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -project TranslateDot.xcodeproj \
  -scheme TranslateDot \
  -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData \
  CODE_SIGNING_ALLOWED=NO test
```

### GitHub Actions 正式发布

当前开发版本为 `VERSION` 文件中的 **1.5.0**。正式发行版本以 Actions 中输入的版本号为准，脚本会将它写入应用版本和安装包文件名；构建号使用 GitHub Run Number。不要将本地测试包的旧版本号当作正式 Release 版本。

在 GitHub 仓库的 **Settings → Environments → release** 中配置以下值（也可使用同名 Repository Secrets / Variables）：

| 类型 | 名称 | 内容 |
| --- | --- | --- |
| Secret | `MACOS_CERTIFICATE_P12_BASE64` | 包含证书与私钥的 Developer ID `.p12` 的 Base64 编码 |
| Secret | `MACOS_CERTIFICATE_PASSWORD` | 该 `.p12` 的导入密码 |
| Secret | `APP_STORE_CONNECT_API_KEY` | 团队 API Key `.p8` 的完整内容 |
| Variable | `APPLE_TEAM_ID` | Developer Team ID |
| Variable | `APP_STORE_CONNECT_KEY_ID` | API Key ID |
| Variable | `APP_STORE_CONNECT_ISSUER_ID` | 团队 API Key 的 Issuer UUID |

Base64 是编码，不是加密，证书编码和私钥均不能提交到仓库。可通过 GitHub CLI 从文件直接设置 Secret，避免生成要提交的密钥文件：

```bash
base64 -i /path/to/DeveloperID.p12 | gh secret set MACOS_CERTIFICATE_P12_BASE64 --env release
gh secret set MACOS_CERTIFICATE_PASSWORD --env release
gh secret set APP_STORE_CONNECT_API_KEY --env release < /path/to/AuthKey_YOUR_KEY_ID.p8
```

将代码合入默认分支后，打开 **Actions → Build DMG & Release → Run workflow**，输入 `1.5.0` 等尚未发布的三段数字版本号。流程会：

1. 在 macOS Runner 的临时钥匙串中导入签名身份和公证凭据。
2. 调用通用 `scripts/package_macos.sh`，构建 Intel / Apple Silicon 通用版本，完成 Developer ID 签名、公证及票据验证。
3. 清除临时钥匙串、证书和 API Key 文件，仅上传经过验证的 DMG / ZIP。
4. 在不接触签名私钥的独立发布任务中创建 tag 和 GitHub Release，并自动生成发布说明。

缺少凭据、签名或公证失败时会停止发布，正式发布不会退回临时签名。可在 `release` Environment 配置默认分支限制和所需审核规则。流程无需将团队账号、证书指纹或实际密钥写入脚本。

### 本地打包（可选）

保留 `.sh` 是为了让本地和 Actions 共用一套打包逻辑。仓库只包含通用脚本与空的配置示例：

```bash
cp .env.signing.example .env.signing.local
```

在本机已导入 Developer ID 证书、保存公证凭据的前提下，在被 Git 忽略的 `.env.signing.local` 中填写 `SIGNING_IDENTITY`（证书 SHA-1 或名称）、`SIGNING_TEAM_ID` 和 `NOTARYTOOL_PROFILE`，然后运行：

```bash
./scripts/package_macos.sh
# 或指定版本和构建号
./scripts/package_macos.sh --version 1.5.0 --build 2
```

脚本默认提示版本号，生成 `dist/TranslateDot.app`、`dist/TranslateDot-1.5.0-macOS.zip` 和 `.dmg`。只做本地签名可添加 `--sign-only`；此模式不会生成可正式分发的公证 DMG。`.env.signing.local` 不应填写私钥内容或证书密码，本机凭据由钥匙串管理；Actions 通过环境变量注入，不读取本地配置文件。

签名和公证不能跳过首次辅助功能、录屏授权。从临时签名旧版切换到 Developer ID 版可能需要重新授权一次；之后保持相同 Bundle ID、签名团队，并覆盖安装到 `/Applications/TranslateDot.app`。

## 系统权限说明

macOS 不允许普通应用直接读取其他应用的当前选区。TranslateDot 使用 `AXFocusedUIElement`、`AXSelectedText`、`AXSelectedTextRange` 与 `AXBoundsForRange`，且仅在用户主动按下快捷键时读取当前选区及其位置；权限被拒绝或撤销时，应用会显示引导界面，不会崩溃。

截图翻译需要 macOS 的“屏幕与系统音频录制”权限。TranslateDot 仅在用户按下截图快捷键并主动框选后捕获该区域，不持续录屏，也不申请输入监控权限。全局快捷键由 Carbon hot key 机制的封装库提供，而非全局键盘事件监听。

## 隐私

- 默认由 Apple Translation framework 与系统本地模型完成翻译，无需 API Key
- 备用引擎默认关闭；只有主动点击“使用备用引擎”时才向配置的服务发送当前原文，截图图片不会发送
- 备用引擎支持本机 Ollama 及兼容 Chat Completions 的 HTTPS 接口；API Key 保存到 macOS 钥匙串，配置文件中不含密钥
- 截图 OCR 使用 Apple Vision 在本机完成，截图不会上传，也不会保存
- 最近 20 条翻译仅保留在本次会话的内存中，可主动清空，退出应用即清除，不写入磁盘
- 日志仅记录权限状态、错误类型、状态切换与请求耗时，不记录选择内容
- 直接取词失败时短暂调用原应用的复制命令，读取后恢复原剪贴板，原文不会保留在剪贴板中；仅显式复制、截图提字或回填失败转为复制时，才更新剪贴板

## 故障排查

### 修改 Bundle ID

默认 Bundle ID 为 `com.simon.translatedot`，可在 Xcode 的 Target → Signing & Capabilities → Bundle Identifier 中修改。若之后重新运行工程生成脚本，请同步修改 `scripts/generate_project.rb` 中的 `PRODUCT_BUNDLE_IDENTIFIER`。

修改 Bundle ID 后，macOS 会将其视为新的应用身份，需要重新授予辅助功能权限。

### 重置辅助功能权限

退出 TranslateDot 后执行：

```bash
tccutil reset Accessibility com.simon.translatedot
```

再次运行并按 ⌥D 即可重新走授权流程。若修改过 Bundle ID，请替换命令中的标识符。

### 已授权但仍提示授权

不要同时运行 Xcode DerivedData 与 `/Applications` 中的两份 TranslateDot。先停止 Xcode 中的进程并退出所有 TranslateDot 实例，然后执行上述 `tccutil reset` 命令，从 `/Applications/TranslateDot.app` 重新启动并授权。

应用每次启动最多主动请求一次系统授权弹窗，并在系统设置打开期间自动复检权限。如果同一次启动中持续出现多个授权弹窗，通常表示还有另一份 TranslateDot 正在运行。

## 开发

- `scripts/generate_project.rb`：使用本机 `xcodeproj` Ruby gem 重建工程文件，日常构建不需要运行
- `scripts/generate_app_icons.swift`：从品牌源图重新生成应用图标尺寸集

  ```bash
  swift scripts/generate_app_icons.swift \
    TranslateDot/Resources/Brand/TranslateDotIconMaster.png \
    TranslateDot/Resources/Assets.xcassets/AppIcon.appiconset
  ```

## Roadmap

- [ ] 登录时启动
- [x] Developer ID 签名、公证与直接分发流程
