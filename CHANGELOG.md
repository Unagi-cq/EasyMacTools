# Changelog / 更新日志

## Unreleased

## v0.5.2 — 跨桌面切窗与长标题显示（2026-12-28）

- 按左 Alt + Tab 在不同桌面和显示器之间切换时，窗口按最近使用顺序排列。快速切换时会忽略过期的焦点回调，手动选中窗口后，后台刷新会保留选择。
- 修复选中其他桌面的窗口后仍停在原桌面的问题。切换器会先请求抬起目标窗口，等桌面切换完成后再确认焦点。
- 修复 Chrome 全屏工具栏在其他桌面上多显示为一个窗口的问题。标题相同、位置重叠的独立窗口仍分别保留。
- 同一应用的长标题放不下时，优先省略共同前缀。小尺寸面板底部最多显示两行选中窗口的原始标题。感谢 [@1460787433 提出的建议](https://github.com/Unagi-cq/EasyMacTools/issues/1)。

**English highlights**

- Left Alt + Tab tracks recent focus across Spaces and displays. Delayed focus events no longer override rapid switches, and a refresh preserves your manual selection.
- The switcher raises the selected window before waiting for a Space transition, then confirms focus on the destination desktop.
- Chrome’s fullscreen toolbar no longer appears as an extra window on another Space. Separate windows with identical titles or frames remain selectable.
- Long titles can omit a shared prefix. The compact switcher shows up to two lines of the selected title beneath the cards.

## v0.5.1 — 玻璃截图工具栏、窗口预选与无标题栏贴图

- macOS 26 及以上的截图操作栏使用原生 Liquid Glass，支持降低透明度。菜单栏弹窗右上角显示猫猫应用图标。
- 截图预选跟随当前可见窗口变化，支持小型浮窗、菜单栏应用面板及跨屏窗口，保留单击选窗和拖动自由框选。
- 截图结果使用单排图标，悬停显示功能名称。贴图去掉标题栏和窗口按钮，增加细边框与阴影，随图片缩放，双击或右键可关闭。

**English highlights**

- The compact screenshot toolbar uses native Liquid Glass on macOS 26 and later, with a solid background when Reduce Transparency is enabled. Hover over an icon for its name.
- Window selection now follows visible windows and floating panels across displays. Click to select a window or drag a region.
- Pinned screenshots have a thin outline and shadow, resize with the image and close on double-click. The dashboard now shows the cat app icon.

## v0.5.0 — 滚动长截图、截图美化与桌面黑猫

- 新增区域截图、悬停预选窗口、可继续的滚动长截图和置顶贴图。默认按 F1 开始，支持自定义快捷键。
- 截图美化支持背景、画框、透视和最多三图拼接。导出前可查看尺寸，选择 1080p、4K 或原尺寸排版。
- PNG 编码和文件写入移至后台。贴图管理显示位图用量，达到 12 张或 256 MiB 后保留已有贴图并提示。编辑时关闭贴图会同步更新拼图。
- 截图与切窗预览共用屏幕录制权限状态。新增可选立体窗口卡片、桌面黑猫和黑猫监控主题，更新应用图标和官网。

**English highlights**

- Capture a region or window, resume scrolling captures, pin results and style up to three images together.
- Check output dimensions before exporting. PNG encoding and saving run in the background. Manage pinned images in Screenshot settings.
- Screenshots and window previews share Screen Recording status. Optional depth cards, a desktop cat and a matching dashboard theme are available.

## v0.4.1 — 最近使用顺序与快捷键改进

- 窗口按跨应用、跨屏幕的最近使用顺序排列，卡片右上角显示编号。按住 Alt 循环期间，仍在列表中的窗口保持相对顺序。
- 如果自动预选的窗口消失，切换器会重新选择可用窗口。手动选中的窗口消失时，取消本次切换，避免跳到相邻窗口。
- 自定义快捷键时提示系统保留或已占用的组合。离开设置或 15 秒未完成录制时恢复原快捷键；键帽随当前键盘布局显示。
- 当系统拒绝仅使用 Option 作为修饰键的全局快捷键时，设置会提示改用 Ctrl+Option+Tab 等组合。接管原生 Cmd+Tab 前先确认恢复进程已就绪。
- 读数和布局未变化时复用菜单栏图像，窗口切换器关闭后停止定时检查权限，并减少应用切换触发的后台窗口扫描。

**English highlights**

- Numbered window cards follow a single recent-focus order across apps and displays. Remaining cards keep their relative order while you cycle.
- Shortcut recording explains reserved or unavailable combinations, follows the active keyboard layout, and restores the previous shortcut on timeout or dismissal.
- The menu bar reuses its image when displayed values and layout are unchanged, and the switcher does less work in the background.

## v0.4.0 — 左 Alt+Tab、精确切窗与稳定菜单栏

- 修复多屏幕独立窗口切换：按选中的窗口 ID 激活，避免先激活整个应用导致 Chrome 等应用的其他窗口同时前置；无法定位目标时不再回退到整个应用。
- 菜单栏指标使用固定宽度的左对齐数值区域，电池图标也预留固定位置；数字位数、网速单位或暂时缺失的读数变化时，菜单栏宽度保持稳定。

- 网络采样改为 NET_RT_IFLIST2 的 64 位字节计数，避免 32 位累计流量回绕造成的速率异常。
- 电池状态改为系统电源事件驱动，缓存循环次数和容量诊断；减少重复采样开销，并在启动时更快完成首次 CPU 与网络差值采样。

- 默认窗口切换快捷键改为左 Alt+Tab，重复按键循环，松开 Alt 确认；移除额外的反向、方向键、Enter 和 Esc 全局绑定。保留自定义组合键。
- 精简窗口切换设置，以独立键帽显示组合键，并将详细授权说明和诊断信息折叠。
- 将所有启用的菜单栏组件合成为单张自适应宽度的模板图像，修复只显示首个组件的问题。
- 优先使用辅助功能确认的真实窗口，过滤未确认的当前桌面辅助表面及后台隐藏记录，保留独立多窗口和可确认的跨桌面窗口。
- 减少窗口枚举中的额外 IPC 与 Space 查询，限制辅助功能请求超时；快捷键录制时临时释放旧绑定，避免录制冲突。
- 增加默认快捷键迁移、窗口过滤、网络接口读取和多组件回归测试；托管 CI 验证组件配置，真实 Mac 验证图像渲染，避免虚拟 Metal 驱动中止测试；更新中英文文档与官网。

**English highlights**

- The window switcher now defaults to Left Alt+Tab. Repeated presses cycle forward, releasing Alt confirms, and saved custom shortcuts carry over.
- Window activation targets the selected window on its display or Space. The catalog filters unconfirmed helper windows and retains separate windows from the same app.
- The menu bar shows all selected metrics together with fixed-width readings. Network sampling uses 64-bit counters, and battery readings update on power-source events.

## v0.3.6 — 跨桌面窗口切换与界面优化

- 修复 Cmd+Tab 选中其他桌面或全屏空间的窗口后无法跳转。按所选窗口 ID 请求切换，等窗口出现在目标桌面后再聚焦。
- 本地构建可在登录钥匙串中配置一次签名身份。后续构建自动复用该证书，并在签名校验通过后替换 App。
- 窗口切换面板跟随系统外观。在 macOS 26 及以上使用 Liquid Glass，早期系统使用磨砂背景。
- 窗口卡片自动换行，超出屏幕时可纵向滚动。卡片尺寸有低、中、高三档。
- 窗口卡片显示预览和选中状态，并标记可确认的跨桌面、最小化和隐藏状态。
- 菜单栏改用紧凑的等宽数字。内存和网速采用双行布局，并保留组件顺序、字体和图标设置。
- 减少窗口枚举的重复扫描。后台清单补齐已确认的窗口时，保留当前选择并移除已关闭的目标。
- 改善最小化窗口的筛选和恢复。切换时优先核对窗口 ID，窗口失效时避免误选同一应用的其他窗口。
- 为预览窗口查询和截图请求设置超时，丢弃迟到的结果，优先加载当前选择并合并重复请求。
- 从菜单栏直达「窗口切换」设置。权限检测和快捷键重试各有独立入口，诊断日志在后台写入。

## v0.3.2 — 修复窗口漏项与授权状态

- 屏幕录制权限尚未生效时，按桌面归属识别无标题的跨桌面窗口，保留可确认的窗口并继续过滤辅助窗口。
- 权限设置显示当前 App 的路径以及 macOS 检测到的授权状态，提供重新申请、定位和重启入口。
- 如果旧版的同名条目已开启但权限未生效，请在「窗口切换」设置定位当前 App。在 macOS 系统设置中移除旧条目，添加并启用当前 App，然后重启 EasyMacTools。

- Recover identifiable windows on other Spaces when macOS withholds their titles. Toolbars and backing windows are filtered.
- Window Switching settings show the running app’s path and effective permissions. If macOS still lists a stale grant after an update, remove that entry, add and enable the current app, then relaunch it.

## v0.3.1 — 窗口筛选与统一权限设置

- 过滤 Chrome 隐藏工具条、应用内部辅助窗口、微型窗口以及没有窗口的应用条目；保留同一应用的多个真实窗口和可确认的其他桌面正常窗口。
- 最小化窗口改为设置中按需启用，仅加入辅助功能确认的正常最小化窗口。
- 辅助功能、屏幕录制的授权入口、说明及状态统一放到设置的「系统权限与授权」，切换面板移除全部授权按钮和权限提示。
- 未开启预览或未授权时使用紧凑面板，不再在每张卡片重复显示权限占位内容。

## v0.3.0 — 独立多窗口与画面预览

- 合并 WindowServer 与辅助功能窗口列表，按独立窗口 ID 区分同一 Chrome 的多个窗口；辅助功能读取失败或只返回部分窗口时仍保留其他窗口，不再合并成单个应用条目。
- 首次 Cmd+Tab 即读取当前窗口快照，修复缓存尚未完成时只能看到一个应用的问题；匹配与聚焦支持同名、重叠窗口，并保留最小化窗口恢复。
- 切换面板增加窗口缩略图和选中窗口的大图，选中项优先加载并约每 0.9 秒刷新；使用 ScreenCaptureKit，兼容 macOS 13（单帧流）及 macOS 14+（截图 API）。
- 设置增加预览开关、屏幕录制授权入口和权限状态。画面仅在切换期间按需读取，退出面板即释放内存，不保存、不上传、不采集音频；未授权或窗口无法捕获时显示明确提示。

## v0.2.1 — 修复面板高度

- 新增产品官网，使用 GitHub Pages 自动部署；提供功能演示、安装指南与最新 Release 下载入口。
- 新增版本标签触发的自动发布：Apple Silicon / Intel 原生测试与构建，生成 DMG、ZIP、SHA-256 校验文件；全部构建通过后发布 Release。

- 根据组件内容的实际自然高度计算菜单栏面板尺寸，超过屏幕可用高度时才滚动，减少空白及截断。
- 缩减紧凑模式的卡片间距、内边距与数字标题高度；调整组件和历史趋势设置时自动重新计算。
- 偏好设置窗口初始高度受屏幕可用高度限制。

## v0.2.0 — EasyMacTools

- 项目、产品、源码入口以及日志目录更名为 EasyMacTools；版本升级至 0.2.0。为保留已保存的用户设置及尽可能维持系统权限身份，暂时保留历史 Bundle ID `com.unagi.macpulse`。旧版应用不应与新版同时运行。
- 菜单栏齿轮打开独立偏好设置窗口。登录启动通过 macOS 13+ 的 SMAppService 管理，如系统要求批准，请在系统设置的登录项中操作。
- 内存缓存是 external 与 purgeable 页的估算，不保证与活动监视器完全一致。内存单位按 1024 进制换算。电池时间由系统估算，循环次数与容量健康估算基于可读取的电池硬件数据，不代表系统健康诊断；无数据时显示 —；台式机可能没有内置电池。
- 网络速率为已启用 en* 接口的计数器差值，包含局域网及互联网流量，不重复统计虚拟隧道；接口切换、计数器回绕或首采样时可能暂不可用。
- 调整采样间隔会重建定时器与清空历史采样。设置均在本机保存。
- 图标资源已经包含在项目中；如需重新生成，运行 `bash ./Scripts/generate-icon.sh`（依赖 Swift、sips、Python 3）。

## v0.1.6 — 修复首次切换后退回系统切换器

根据 v0.1.5 的实际诊断日志，前台应用切换时旧版辅助功能检测从 true 变成 false，随即注销 Carbon 快捷键。新版将快捷键注册、维护、事件派发与辅助功能权限完全解耦。辅助功能只决定窗口识别与精确聚焦是否可用；窗口查询和聚焦由系统 AX API 的实际返回结果决定，授权不可用时显示应用级备选。不因权限变化注销快捷键。日志记录每次实际接受的快捷键、AX API 返回码及停止注册的原因。

## v0.1.5 — 全局 Carbon 事件分发

全局快捷键与处理器均注册到 Carbon 全局事件分发目标，独立处理按下和释放。前台应用切换后重新确认原生 Cmd+Tab 的接管状态。诊断日志位于 `~/Library/Logs/EasyMacTools/shortcuts.log`，只记录本应用注册的快捷键 ID、注册结果、接管与窗口切换生命周期；不会记录任意键盘输入或窗口标题，日志最大约 64 KB。可从面板「诊断日志」按钮打开。

## v0.1.4 — 连续切换

窗口选择结束和快捷键接管分别维护。在目标应用激活后及后台定期检查原生快捷键状态，若系统重新启用原生 Cmd+Tab，则尝试在保持 Carbon 注册的情况下恢复接管；恢复保护进程退出或恢复失败时停止接管并显示具体原因。Command 松开需连续三次检测均为松开，避免单次采样误判。

## -9878 快捷键冲突

在 v0.1.3 中先启动恢复保护并释放系统 Cmd+Tab，再注册 Carbon 快捷键。若检测到其他切换器占用，界面提示退出或解除绑定，并自动恢复之前的系统快捷键状态。如果未发现已知冲突软件，独占注册失败时会尝试共享注册，须在 30 秒内收到真实 Cmd+Tab；否则自动恢复原本的系统快捷键，等待手动重新检测。
