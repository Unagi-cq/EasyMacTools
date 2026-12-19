import SwiftUI
import AppKit
import ServiceManagement

final class SettingsWindow: ObservableObject {
    static let shared = SettingsWindow()
    @Published var page = SettingsView.Page.general
    private(set) var window: NSWindow?

    func close() { window?.close() }

    func show(preferences: Preferences, switcher: WindowSwitcher, page requestedPage: SettingsView.Page? = nil) {
        if let requestedPage { page = requestedPage }
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(preferences: preferences, switcher: switcher, navigation: self)
        let visibleHeight = NSScreen.main?.visibleFrame.height ?? 900
        let initialHeight = min(680, max(180, visibleHeight - 52))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 590, height: initialHeight),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "EasyMacTools · 偏好设置"
        window.contentView = NSHostingView(rootView: view)
        window.minSize = NSSize(width: 490, height: min(480, initialHeight))
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var switcher: WindowSwitcher
    @ObservedObject var navigation: SettingsWindow
    @ObservedObject private var screenAccess = ScreenAccess.shared
    @State private var confirmClosePins = false
    @ObservedObject private var screenshots = ScreenshotController.shared
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError = ""
    @State private var relaunchError = ""
    @State private var diagnosticsExpanded = false

    enum Page: String, CaseIterable, Identifiable {
        case general, display, modules, switcher, screenshot
        var id: String { rawValue }
        var title: String {
            switch self { case .general: return "通用"; case .display: return "显示"; case .modules: return "组件"; case .switcher: return "窗口切换"; case .screenshot: return "截图" }
        }
        var icon: String {
            switch self { case .general: return "gearshape"; case .display: return "display"; case .modules: return "square.grid.2x2"; case .switcher: return "macwindow.on.rectangle"; case .screenshot: return "viewfinder" }
        }
    }

    var body: some View {
        let page = navigation.page
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppInfo.name).font(.title2.weight(.semibold))
                    Text("让 Mac 更简单、更高效 · v\(AppInfo.version)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(20)
            HStack(spacing: 6) {
                ForEach(Page.allCases) { item in
                    Button {
                        navigation.page = item
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: item.icon).font(.system(size: 19))
                            Text(item.title).font(.caption.weight(.medium))
                        }.frame(maxWidth: .infinity).padding(.vertical, 10)
                         .foregroundStyle(page == item ? Color.accentColor : Color.secondary)
                         .background(page == item ? Color.accentColor.opacity(0.10) : .clear,
                                     in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 20).padding(.bottom, 12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch page {
                    case .general: general
                    case .display: display
                    case .modules: modules
                    case .switcher: switcherSettings
                    case .screenshot: screenshotSettings
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }.id(page)
            Divider()
            HStack {
                Text("更改自动保存").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("关闭") { navigation.close() }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .onAppear {
            refreshLogin()
            screenAccess.refresh()
            if page == .switcher { switcher.checkPermissions() }
        }
        .onChange(of: page) { newPage in
            if newPage != .screenshot { screenshots.endShortcutRecording() }
            else { screenAccess.refresh() }
            if newPage == .switcher { switcher.checkPermissions() }
            else if switcher.isRecordingShortcut { switcher.endShortcutRecording() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if let closing = notification.object as? NSWindow, closing === navigation.window { screenshots.endShortcutRecording() }
            if let closing = notification.object as? NSWindow, closing === navigation.window,
               switcher.isRecordingShortcut { switcher.endShortcutRecording() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLogin()
            screenAccess.refresh()
            if page == .switcher { switcher.checkPermissions() }
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("登录与启动", subtitle: "选择是否随 macOS 登录启动。") {
                Toggle("登录时启动 EasyMacTools", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: { setLogin($0) }))
                if loginStatus == .requiresApproval {
                    Text("尚需系统批准，请在登录项设置中允许。").font(.caption).foregroundStyle(.orange)
                }
                if !loginError.isEmpty {
                    Text(loginError).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                }
                Button("打开系统登录项设置") { SMAppService.openSystemSettingsLoginItems() }
            }
            section("刷新频率", subtitle: "采样间隔越长，资源监控自身开销越低。") {
                Picker("资源监控刷新间隔", selection: $preferences.interval) {
                    ForEach(Preferences.intervals, id: \.self) { seconds in Text("\(Int(seconds)) 秒").tag(seconds) }
                }.pickerStyle(.menu)
            }
            section("关于") {
                LabeledContent("版本", value: AppInfo.version)
                LabeledContent("系统要求", value: "macOS 13+")
                Button("在 Finder 中定位应用") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
            }
        }
    }

    private var display: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("黑猫", subtitle: "黑猫跟随 CPU、内存、充电和网络状态变化。单击查看读数，拖动换位置，右键查看更多操作。") {
                HStack(spacing: 20) {
                    CatFace(mood: .normal).frame(width: 80, height: 45)
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("黑猫监控面板主题", isOn: $preferences.catTheme)
                        Toggle("显示桌面黑猫", isOn: $preferences.desktopCat)
                    }
                }
                if preferences.desktopCat {
                    Slider(value: $preferences.catSize, in: 96...200, step: 4) { Text("大小") }
                    Slider(value: $preferences.catOpacity, in: 0.3...1) { Text("透明度") }
                    Toggle("拖动结束时吸附到附近的窗口上沿", isOn: $preferences.catSnap)
                    Button("移回当前屏幕") { DesktopCat.shared.recenter() }
                }
            }
            section("菜单栏与面板", subtitle: "即时生效，自动适配 macOS 浅色和深色模式。") {
                Toggle("在菜单栏显示监控数据", isOn: $preferences.showMenuMetrics)
                Toggle("显示组件图标", isOn: $preferences.showIcons)
                Picker("显示密度", selection: $preferences.compact) {
                    Text("紧凑").tag(true); Text("舒展").tag(false)
                }.pickerStyle(.segmented)
                Picker("数字字体", selection: $preferences.monospaced) {
                    Text("等宽").tag(true); Text("系统默认").tag(false)
                }.pickerStyle(.segmented)
            }
            section("历史趋势", subtitle: "CPU 和内存保留最近 60 个采样点。") {
                Toggle("在监控面板显示趋势图", isOn: $preferences.showHistory)
            }
            section("恢复默认") {
                Button("恢复监控显示默认设置") { preferences.reset() }
                Text("不会改变登录启动或窗口切换器授权状态。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var modules: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("菜单栏组件", subtitle: "添加、移除和调整组件顺序。全部移除时仍会保留应用图标。") {
                moduleEditor(binding: $preferences.menuModules)
            }
            section("监控面板组件", subtitle: "单独选择弹出面板显示的组件及顺序。") {
                moduleEditor(binding: $preferences.dashboardModules)
            }
        }
    }

    private func moduleEditor(binding: Binding<[MonitorModule]>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("已启用").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            if binding.wrappedValue.isEmpty {
                Text("无组件").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(binding.wrappedValue) { module in
                HStack(spacing: 8) {
                    Label(module.title, systemImage: module.symbol)
                    Spacer()
                    Button { move(module, offset: -1, binding: binding) } label: { Image(systemName: "chevron.up") }
                        .disabled(binding.wrappedValue.first == module).help("上移")
                    Button { move(module, offset: 1, binding: binding) } label: { Image(systemName: "chevron.down") }
                        .disabled(binding.wrappedValue.last == module).help("下移")
                    Button { binding.wrappedValue.removeAll { $0 == module } } label: { Image(systemName: "minus.circle") }
                        .help("移除")
                }.buttonStyle(.borderless).padding(7)
                 .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
            }
            let available = MonitorModule.allCases.filter { !binding.wrappedValue.contains($0) }
            if !available.isEmpty {
                Text("可添加").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                HStack {
                    ForEach(available) { module in
                        Button { binding.wrappedValue.append(module) } label: {
                            Label(module.title, systemImage: "plus.circle")
                        }
                    }
                }
            }
        }
    }

    private func move(_ module: MonitorModule, offset: Int, binding: Binding<[MonitorModule]>) {
        var items = binding.wrappedValue
        guard let index = items.firstIndex(of: module), items.indices.contains(index + offset) else { return }
        items.swapAt(index, index + offset)
        binding.wrappedValue = items
    }

    private var switcherSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("窗口切换器") {
                Toggle("启用窗口切换器", isOn: Binding(get: { switcher.enabled }, set: { switcher.setEnabled($0) }))
                if switcher.enabled && !switcher.listening && !switcher.isRecordingShortcut {
                    HStack {
                        Text(switcher.listenerDetail).font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button("重试") { switcher.retryShortcut() }
                    }
                }
                Divider()
                HStack(spacing: 8) {
                    Text("切换快捷键")
                    Spacer()
                    ForEach(Array(ShortcutFormat.keyCaps(keyCode: switcher.shortcutKeyCode,
                                                        modifiers: switcher.shortcutModifiers).enumerated()), id: \.offset) { index, key in
                        if index > 0 { Text("+").foregroundStyle(.secondary) }
                        Text(key)
                            .font(.system(.body, design: .monospaced).weight(.medium))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.16)))
                    }
                }
                HStack {
                    Text(switcher.isRecordingShortcut
                         ? (switcher.recordingNotice.isEmpty ? "按下组合键，Esc 取消（15 秒内有效）" : switcher.recordingNotice)
                         : "连续按键循环，松开修饰键确认")
                        .font(.caption).foregroundStyle(switcher.isRecordingShortcut ? Color.orange : Color.secondary)
                    Spacer()
                    Button(switcher.isRecordingShortcut ? "取消" : "自定义") {
                        if switcher.isRecordingShortcut { switcher.endShortcutRecording() }
                        else { switcher.beginShortcutRecording() }
                    }
                    Button("恢复默认") {
                        switcher.setShortcut(keyCode: ShortcutFormat.defaultKeyCode, modifiers: ShortcutFormat.defaultModifiers)
                    }
                    .disabled(!switcher.isRecordingShortcut && ShortcutFormat.isLeftOptionTab(keyCode: switcher.shortcutKeyCode, modifiers: switcher.shortcutModifiers))
                }
            }
            section("窗口范围与外观") {
                Toggle("立体卡片与黑猫选中标记", isOn: $switcher.depthCards)
                Text("多屏时按所在显示器标注卡片，保持最近使用顺序。开启减少动态效果时取消倾斜与弹跳。")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("显示最小化窗口", isOn: Binding(get: { switcher.showMinimizedWindows }, set: { switcher.setShowMinimizedWindows($0) }))
                Toggle("显示窗口画面预览", isOn: Binding(get: { switcher.previewsEnabled }, set: { switcher.setPreviewsEnabled($0) }))
                Picker("卡片尺寸", selection: Binding(get: { switcher.cardSize }, set: { switcher.setCardSize($0) })) {
                    ForEach(SwitcherCardSize.allCases) { size in Text(size.title).tag(size) }
                }.pickerStyle(.segmented)
            }
            permissions
            DisclosureGroup("高级诊断", isExpanded: $diagnosticsExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    statusRow("快捷键", switcher.listenerDetail, color: switcher.listening ? .green : .secondary)
                    statusRow("输入监控", switcher.inputMonitoring ? "已授权" : "未单独授权", color: .secondary)
                    Text(switcher.windowInventoryDetail)
                    if let last = switcher.lastShortcut {
                        Text("已收到快捷键：\(switcher.shortcutCount) 次 · \(last.formatted(date: .omitted, time: .standard))")
                    }
                    if switcher.repairCount > 0 { Text("已恢复接管 \(switcher.repairCount) 次") }
                    if !switcher.lastSwitchResult.isEmpty { Text(switcher.lastSwitchResult) }
                    WindowPreviewPermissionStatus(store: switcher.previews)
                    Text(switcher.applicationPath).font(.caption.monospaced()).textSelection(.enabled)
                    if !switcher.trusted || !screenAccess.allowed {
                        Text("若授权未生效，请在系统设置移除旧条目，添加当前 App 后重启。")
                    }
                    HStack {
                        Button("定位 App") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                        Button("诊断日志") {
                            ShortcutTrace.flush()
                            NSWorkspace.shared.activateFileViewerSelecting([ShortcutTrace.url])
                        }
                    }
                }.font(.caption).foregroundStyle(.secondary).padding(.top, 8)
            }
        }
    }

    private var screenshotSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("截图快捷键", subtitle: "全局生效，截图后可复制、保存或固定为置顶浮窗。") {
                Toggle("启用截图快捷键", isOn: Binding(get: { screenshots.enabled }, set: { screenshots.setEnabled($0) }))
                HStack {
                    Text(screenshots.shortcutName).font(.system(.body, design: .monospaced).weight(.medium))
                        .padding(8).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    Spacer()
                    Button(screenshots.isRecordingShortcut ? "取消录制" : "自定义") {
                        switcher.endShortcutRecording()
                        if screenshots.isRecordingShortcut { screenshots.endShortcutRecording() }
                        else { screenshots.beginShortcutRecording() }
                    }
                    Button("恢复 F1") { _ = screenshots.setShortcut(code: ScreenshotShortcut.defaultKeyCode, modifiers: 0) }
                }
                if screenshots.isRecordingShortcut {
                    Text("按下功能键或组合键，Esc 取消（15 秒内有效）").font(.caption).foregroundStyle(.orange)
                }
                if !screenshots.recordingNotice.isEmpty { Text(screenshots.recordingNotice).font(.caption).foregroundStyle(.orange) }
                HStack {
                    Text(screenshots.shortcutDetail).font(.caption).foregroundStyle(screenshots.listening ? Color.secondary : Color.orange)
                    Spacer()
                    if screenshots.enabled && !screenshots.isRecordingShortcut { Button("重试") { screenshots.retryShortcut() } }
                }
                Text("F1 可能被亮度等系统功能占用。可按 Fn/🌐 + F1，或在系统设置 → 键盘 → 键盘快捷键 → 功能键中检查设置；也可改为 Ctrl + Option + S。本应用不会修改系统功能键设置。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("进入截图后，鼠标悬停可预选窗口，单击确认；拖动可自由框选。跨屏窗口仅选择鼠标所在屏幕内的部分。").font(.caption).foregroundStyle(.secondary)
                Button("开始区域截图") { screenshots.begin() }.disabled(screenshots.busy || screenshots.isRecordingShortcut)
            }
            section("贴图管理") {
                Text("已固定 \(screenshots.pinBytes.count) / 12 张 · 位图约 \(screenshots.pinnedBytes / 1_048_576) / 256 MiB")
                HStack {
                    Button("显示全部") { screenshots.showPins() }
                    Button("关闭全部…") { confirmClosePins = true }
                        .confirmationDialog("关闭所有贴图？未保存的贴图将丢失。", isPresented: $confirmClosePins) {
                            Button("关闭全部", role: .destructive) { screenshots.closePins() }
                        }
                }.disabled(screenshots.pinBytes.isEmpty)
            }
            section("截图美化") {
                Text("截图后选择“美化”，调整背景、角度和画幅，或加入最多两张已固定的贴图。返回原图后仍可继续长截图。")
                    .font(.callout)
            }
            section("滚动长截图", subtitle: "选区完成后点“滚动长截图”，将鼠标放在选区内缓慢滚动，再点“完成”。") {
                Text("连续画面需保留至少约四分之一重叠。支持上下滚动并去重；若匹配失败，会保留已拼接部分并提示。请让选区避开固定标题栏、滚动条和动画；不要在捕获中切换窗口、缩放或移动内容。")
                Text("每次选择一块显示器内的区域，按该屏幕的 Retina 比例输出 PNG。长图上限为 24000 像素高或 4000 万像素。贴图可直接拖动，滚轮缩放，Ctrl+滚轮调整透明度，双击或 Esc 关闭；截图结果内按 F3 也可贴图。")
                Text("截图只在操作期间保留于内存，复制或保存后结束；应用自身的工具栏和浮窗不进入截图。")
            }.font(.callout)
            section("屏幕录制权限") {
                HStack {
                    Text(screenAccess.allowed ? "已授权" : "未授权").foregroundStyle(screenAccess.allowed ? Color.green : Color.orange)
                    Spacer()
                    Button("系统设置") { screenAccess.openSettings() }
                    if !screenAccess.allowed { Button("授权") { screenAccess.request() } }
                    Button("重新检测") { screenAccess.refresh() }
                }
                Text("截图使用屏幕录制权限；无需额外开启辅助功能。授权后若仍无法捕获，请重启当前 App。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var permissions: some View {
        section("系统权限") {
            HStack {
                Text("辅助功能")
                Spacer()
                Text(switcher.trusted ? "已授权" : "未授权").foregroundStyle(switcher.trusted ? Color.green : Color.orange)
                Button("设置") { switcher.openAccessibilitySettings() }
                if !switcher.trusted { Button("授权") { switcher.requestAccessibility() } }
            }
            HStack {
                Text("屏幕录制")
                Spacer()
                Text(screenAccess.allowed ? "已授权" : "未授权").foregroundStyle(screenAccess.allowed ? Color.green : Color.orange)
                Button("设置") { screenAccess.openSettings() }
                if !screenAccess.allowed { Button("授权") { switcher.requestScreenRecording() } }
            }
            if !switcher.trusted || (switcher.previewsEnabled && !screenAccess.allowed) {
                Text("辅助功能用于精确切换窗口；屏幕录制用于窗口预览和截图。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("重新检测") { switcher.checkPermissions() }
                if Bundle.main.bundleURL.pathExtension == "app" {
                    Button("重启应用") { relaunch() }
                }
            }
            if !relaunchError.isEmpty { Text(relaunchError).font(.caption).foregroundStyle(.orange) }
        }
    }

    private func relaunch() {
        // Reopen the same bundle after AppKit terminates and releases Cmd+Tab.
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/bin/sh")
        reopen.arguments = ["-c", """
            retries=40
            while /bin/kill -0 "$1" 2>/dev/null; do
                [ "$retries" -gt 0 ] || exit 1
                retries=$((retries - 1))
                /bin/sleep 0.25
            done
            exec /usr/bin/open -n "$2"
            """, "relaunch", String(ProcessInfo.processInfo.processIdentifier), switcher.applicationPath]
        do {
            try reopen.run()
            NSApp.terminate(nil)
        } catch {
            relaunchError = "无法重启。请退出后在访达中打开当前 App。"
        }
    }

    private func section<C: View>(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 12) { content() }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7))
        }
    }
    private func statusRow(_ title: String, _ value: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).fixedSize(horizontal: true, vertical: false)
            Spacer()
            Text(value).foregroundStyle(color).multilineTextAlignment(.trailing)
        }.font(.callout)
    }
    private func refreshLogin() { loginStatus = SMAppService.mainApp.status }
    private func setLogin(_ enabled: Bool) {
        loginError = ""
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { loginError = "无法修改登录项：\(error.localizedDescription)" }
        refreshLogin()
    }
}

private struct WindowPreviewPermissionStatus: View {
    @ObservedObject var store: WindowPreviewStore
    var body: some View {
        if !store.notice.isEmpty && !store.notice.hasPrefix("正在") {
            Text(store.notice).font(.caption).foregroundStyle(.secondary)
        }
    }
}
