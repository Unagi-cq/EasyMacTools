<div align="center">
  <img src="Assets/AppIcon.png" width="120" alt="EasyMacTools icon" />
  <h1>EasyMacTools</h1>
  <p><strong>轻量、原生、开源的 macOS 效率工具箱。</strong></p>
  <p>Swift · SwiftUI · AppKit · 无第三方运行时依赖</p>
  <p><a href="https://unagi-cq.github.io/EasyMacTools/">产品官网</a> · <a href="https://github.com/Unagi-cq/EasyMacTools/releases/latest">下载最新版</a> · <a href="README.en.md">English</a> · <a href="CHANGELOG.md">更新日志</a> · <a href="CONTRIBUTING.md">贡献指南</a> · <a href="LICENSE">MIT License</a></p>
</div>

## ✨ 功能

| 模块 | 功能 |
| --- | --- |
| CPU | 总体使用率、用户态 / 系统态 / Nice 明细、可选历史趋势 |
| 内存 | 已用、可用、App、联动（wired）、压缩及缓存估算 |
| 电池 | 电量、供电方式、充电状态、剩余时间、循环次数与容量估算；电源事件驱动更新 |
| 网络 | Wi-Fi / Ethernet 接口实时上传和下载速率，64 位流量计数 |
| 菜单栏 | CPU、内存、电池、网络可同时显示。固定宽度的数值区域保持布局稳定，自定义顺序、图标、字体和显示密度 |
| 偏好设置 | 登录启动、刷新间隔（1/2/3/5/10 秒）、独立面板组件配置 |
| 窗口切换 | 左 Alt+Tab 按最近使用顺序循环，支持跨桌面和跨屏切换、编号卡片、画面预览与最小化窗口恢复 |
| 截图 | 可配置全局 F1、区域截图、PNG 复制/保存、置顶浮窗及滚轮长截图 |

桌面黑猫、黑猫监控面板主题和立体切窗卡片，可在偏好设置中分别开启。单击桌面黑猫切换读数，拖动调整位置，右键打开更多选项。

窗口切换功能默认关闭；截图快捷键默认 F1，可在设置中关闭。截图只在主动操作时捕获，不使用云服务，不上传监控数据。

> [v0.5.2](https://github.com/Unagi-cq/EasyMacTools/releases/tag/v0.5.2) 改进了跨桌面切换和最近使用排序，修复了 Chrome 全屏工具栏多占一张卡片的问题。小卡片也能区分同前缀的项目名。

## 🚀 快速开始

从 [GitHub Releases](https://github.com/Unagi-cq/EasyMacTools/releases/latest) 下载适合芯片的 DMG 或 ZIP：M 系列选择 `arm64`，Intel 选择 `x86_64`。打开 DMG 后将 App 拖入「应用程序」。可使用随附的 `SHA256SUMS.txt` 校验下载。

- macOS 13 Ventura 或更新版本。
- Apple Silicon 和 Intel 安装包均通过对应架构的构建与逻辑测试。实际切窗和系统授权请以本机表现为准。
- 从源码构建需要 Swift 5.9+（Xcode 或 Command Line Tools）。

```bash
git clone https://github.com/Unagi-cq/EasyMacTools.git
cd EasyMacTools
bash ./build.sh
open dist/EasyMacTools.app
```

打开后点击菜单栏图标查看监控，点击齿轮进入偏好设置。

经常在同一台 Mac 上从源码构建时，运行一次 `bash ./Scripts/setup-local-signing.sh`。后续 `bash ./build.sh` 会复用钥匙串中的本地签名证书。首次签名时，钥匙串可能要求允许 `codesign` 使用这把签名密钥。首次从临时签名切换时需重新授权一次，后续请继续使用同一证书和 App 路径。更新前先退出 App。

未配置本地签名时使用 ad-hoc 签名。可通过 `SIGN_IDENTITY="你的签名身份" bash ./build.sh` 指定证书。GitHub 安装包使用 ad-hoc 签名，未经 Apple 公证。

## 🪟 可选窗口切换器

1. 在偏好设置 → 窗口切换中启用。
2. 在系统设置中授予辅助功能权限，以精确聚焦到选中的窗口。
3. 在「窗口范围与外观」中选择低、中、高三档卡片尺寸。窗口会自动换行，超出屏幕时纵向滚动。
4. 如需在卡片中显示窗口画面，在偏好设置中授权屏幕录制。部分系统授权后需重新启动 App。
5. 避免与其他全局快捷键工具冲突。

只显示正常窗口，过滤隐藏工具条、内部辅助窗口及没有窗口的应用；同一应用的多个窗口和可确认的其他桌面正常窗口仍分别保留。需要最小化窗口时，在「窗口范围与外观」中开启「显示最小化窗口」。辅助功能与屏幕录制的授权、状态和说明统一在设置的「系统权限」中管理，切换面板不展示授权提示。

若系统设置中已有同名条目，但当前 App 的权限仍未生效，请展开「高级诊断」，使用「定位 App」核对路径。临时签名的构建更新后可能需要重新授权。移除旧条目，添加当前 App 并开启对应权限，然后重启 EasyMacTools。

| 快捷键 | 操作 |
| --- | --- |
| 左 Alt（Option）+ Tab | 循环选择下一个窗口 |
| 松开左 Alt | 确认切换 |

卡片右上角显示切换顺序。不同应用、桌面和显示器上的窗口按最近使用顺序一起排列。连续按 Tab 选中窗口后，后台刷新会保留你的选择。

如果 IDEA 项目名分别为 `company-platform-api` 和 `company-platform-web`，卡片空间不足时会显示 `…api` 和 `…web`。使用小尺寸卡片时，面板底部还会显示选中窗口的原始标题，最多两行。

切换时，EasyMacTools 会按所选窗口的 ID 请求激活，避免同一应用在其他屏幕上的窗口被一起带到前台。缺少辅助功能权限或目标已关闭时，切换会结束，并在「高级诊断」中显示结果。

在「切换快捷键」中点击「自定义」录制，或点击「恢复默认」还原。键帽随当前键盘布局显示，系统保留或已被占用的组合会提示换一个。离开设置、按 Esc 或 15 秒未完成录制时，会恢复原快捷键。如果 macOS 拒绝仅使用 Option 作为修饰键的组合，可以试用 Ctrl+Option+Tab。旧默认 Command+Tab 会迁移至左 Alt+Tab，其他已保存组合键保留。

窗口列表优先采用辅助功能已确认的窗口，并保留可确认归属的其他桌面窗口。同一应用的多个真实窗口独立列出。辅助功能无法读取时，可见的 WindowServer 窗口仍可用于列表，精确切换需要辅助功能授权。跨桌面识别使用 SkyLight，兼容性可能随 macOS 更新变化。选择 Command+Tab 作为自定义组合键时，EasyMacTools 会接管原生快捷键，并在关闭时尝试恢复。

## 📷 区域截图与长截图

1. 在「偏好设置 → 截图」授权屏幕录制。截图无需辅助功能权限；某些系统需要授权后重启 App。
2. 按 F1，或点击监控面板中的「区域截图」。如果 F1 控制亮度，使用 Fn/🌐 + F1，或在设置中录制其他组合（例如 Ctrl+Option+S）。应用不会修改系统功能键设置；快捷键被占用会提示。
3. 进入截图后会预选鼠标下的窗口，移动鼠标可切换高亮，单击确认；也可在任一显示器上拖动自由框选，右键或 Esc 取消。再次按截图快捷键可返回当前截图。重叠窗口优先选择鼠标下最上层的窗口，跨屏窗口按所在屏幕裁切。单次选区限一块显示器，按其 Retina 比例输出。选区旁的单排图标依次为取消、滚动长截图、美化、贴图、保存和复制，悬停可查看功能名；Enter/Cmd+C 复制、Cmd+S 保存，F3 将当前截图贴到屏幕（F3 只在截图结果中生效）。
4. 「贴图」在选区位置创建无边框置顶浮窗，可直接拖动图片移动、以鼠标位置为中心滚轮缩放、Ctrl+滚轮调透明度；双击或按 Esc 关闭，右键可恢复原始大小和透明度、适合屏幕或关闭贴图。固定的截图不随下次截图取消而消失。
5. 选区高度至少为 32 像素时可使用「滚动长截图」。点击后，将鼠标放在选区内，缓慢滚动滚轮或触控板，停止片刻等待拼接，再继续滚动，最后点击「完成」。应用会等待画面稳定，最多等 1 秒，再合成长图。工具栏可以拖开。可向上或向下滚动，回到已捕获区域会去重。
6. 在长图预览中点击「继续长截图」可接着拼接。在继续截图时点击「取消」会回到之前的长图。
7. 点击「美化」可调整背景、画框、倾斜角度和留白，还能从贴图中选两张一起拼图。1080p、4K 分别将长边限制在 1080、3840 像素内。「原尺寸排版」按源图像素计算画布，透视仍会改变图像比例。画布上限为 4000 万像素、长边 32000 像素。需要逐像素保留原图时，返回原图直接保存。
8. 复制和保存 PNG 时，应用在后台编码。进入「偏好设置 → 截图 → 贴图管理」可查看用量、显示全部或确认关闭全部。最多固定 12 张，位图合计不超过 256 MiB。达到上限时请先关闭部分贴图。

长截图根据连续帧的重叠内容匹配，不根据滚轮距离猜测位移。相邻有效帧至少保留约四分之一重叠。匹配不可靠、重复纹理或跳跃过大时，保留已完成内容并提示；可滚回上一位置重试。选区应避开固定标题栏、动画和滚动条，捕获时不要切换页面、移动窗口或缩放。单张长图限高 24000 像素、总计 4000 万像素。受保护内容可能无法捕获。

截图通过 ScreenCaptureKit 按需读取，不采集音频；应用自身的选区边框、工具栏和浮窗不会进入结果。只在用户选择保存时写文件；复制写入系统剪贴板，固定的图像保留至关闭浮窗或退出应用。

## 🛡️ 隐私及限制

- CPU 使用 Mach 计数器采样差值；内存统计是估算值，可能与活动监视器不同。
- 电池状态随系统电源事件刷新，循环次数和容量等硬件诊断采用最多五分钟的查询缓存。容量健康为估算，非系统健康诊断；台式机通常没有内置电池。
- 网络使用启用的 en* 接口的 64 位累计字节计数计算差值，包括局域网流量，不重复统计虚拟隧道。
- 通过系统 WindowServer 与辅助功能 API 枚举窗口。开启画面预览且获得屏幕录制授权后，仅在切换面板打开期间通过 ScreenCaptureKit 读取窗口画面，选中窗口约每 0.9 秒刷新；画面只保存在内存，关闭面板、禁用预览或撤销权限后清空，不保存文件、不上传、不采集音频。受保护、部分最小化、全屏或跨桌面窗口可能无法预览。
- 私有快捷键 API 无法保证所有 macOS 版本兼容，恢复保护进程提供尽力恢复机制。
- 本地日志：`~/Library/Logs/EasyMacTools/shortcuts.log`；请勿在公开 Issue 中提交含个人信息的日志。
- 保留历史 Bundle ID `com.unagi.macpulse` 以兼容设置。不要同时运行旧 MacPulse 与新版。

更多说明见 [SECURITY.md](SECURITY.md)。

## 🛠️ 开发

```bash
bash ./test.sh                   # 逻辑、截图拼接、实时采样与菜单栏渲染检查
bash ./test.sh --hotkeys         # 可选，在桌面会话中验证 Carbon 快捷键注册与分发
bash ./test.sh --screenshot-ui   # 可选，逐屏测试预选、拖选与取消，需屏幕录制权限
bash ./build.sh                  # 原生 App 构建与签名校验
bash ./Scripts/generate-icon.sh  # 可选：从 Assets/AppIcon.png 生成应用和官网图标
```

```text
EasyMacTools/
├── Assets/                    # 应用图标
├── Sources/EasyMacTools/
│   ├── EntryPoint.swift        # 应用及恢复保护进程入口
│   ├── EasyMacToolsApp.swift   # 菜单栏与监控面板
│   ├── SystemMonitor.swift     # 系统采样
│   ├── Preferences.swift       # 偏好持久化
│   ├── SettingsView.swift      # 设置窗口
│   ├── GlobalShortcut.swift    # 快捷键与恢复保护
│   ├── ShortcutFormat.swift    # 快捷键格式、键帽和默认设置
│   ├── WindowSwitcher.swift    # 窗口切换状态及 UI
│   ├── FocusedWindowTracker.swift # 跟踪已聚焦窗口
│   ├── WindowCatalog.swift     # 窗口枚举与激活
│   ├── WindowIdentity.swift    # 独立窗口 ID 与匹配
│   ├── WindowPreview.swift     # 按需画面预览
│   ├── SwitcherLogic.swift     # 选择逻辑
│   └── ShortcutTrace.swift     # 本地诊断
├── Tests/
├── Scripts/
├── build.sh
└── test.sh
```

GitHub Actions 配置为在 Apple Silicon 与 Intel macOS runner 上编译并运行逻辑测试。托管虚拟机只运行菜单栏组件配置检查，真实 Mac 上的测试还会验证图像渲染；实际窗口切换、系统授权和图形界面仍需真实设备验证。

## 📦 官网与自动发布

- 官网源码在 `docs/`。推送该目录的变更到 `main` 后，`Deploy product website` 工作流自动部署到 [GitHub Pages](https://unagi-cq.github.io/EasyMacTools/)。
- 发布时更新 `Info.plist` 的版本号和构建号，把 `CHANGELOG.md` 中完成的 Unreleased 条目移到对应版本下。提交后推送与版本号匹配的标签，例如 `v0.4.2`。

```bash
git push origin main
git tag -a v0.4.2 -m "EasyMacTools v0.4.2"
git push origin v0.4.2
```

`Build and publish Release` 将在 Apple Silicon 和 Intel runner 上运行测试、构建并校验 App，再生成两个架构的 DMG、ZIP 和统一 `SHA256SUMS.txt`。全部构建成功才公开 Release；版本标签不匹配或已公开的版本会被拒绝，避免覆盖已发布资产。也可在 Actions 中手动运行，填写已有版本标签；所有构建固定到该标签对应的提交，重试时无需移动标签。

本地预览官网：`python3 -m http.server 4173 --directory docs`。本地打包：先 `bash ./build.sh`，再 `bash ./Scripts/package-release.sh`，安装包输出到忽略跟踪的 `artifacts/`。当前自动构建使用 ad-hoc 签名，不含 Apple 开发者证书或公证凭据。

## 🤝 贡献

欢迎提交 Issue、功能建议与 Pull Request，详见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 📄 许可

[MIT License](LICENSE) © 2026 Unagi-cq。EasyMacTools 是独立开源项目，与 Apple 无合作或隶属关系。
