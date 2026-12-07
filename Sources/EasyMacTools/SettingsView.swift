import SwiftUI
import AppKit
import ServiceManagement

final class SettingsWindow: ObservableObject {
    static let shared = SettingsWindow()
    @Published var page = SettingsView.Page.general
    private var window: NSWindow?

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
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError = ""
    @State private var relaunchError = ""

    enum Page: String, CaseIterable, Identifiable {
        case general, display, modules, switcher
        var id: String { rawValue }
        var title: String {
            switch self { case .general: return "通用"; case .display: return "显示"; case .modules: return "组件"; case .switcher: return "窗口切换" }
        }
        var icon: String {
            switch self { case .general: return "gearshape"; case .display: return "display"; case .modules: return "square.grid.2x2"; case .switcher: return "macwindow.on.rectangle" }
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
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }.id(page)
            Divider()
            HStack {
                Text("更改自动保存").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("关闭") { NSApp.keyWindow?.close() }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .onAppear {
            refreshLogin()
            if page == .switcher { switcher.checkPermissions() }
        }
        .onChange(of: page) { newPage in
            if newPage == .switcher { switcher.checkPermissions() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLogin()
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
            section("Command + Tab", subtitle: "Windows 风格的窗口级切换；关闭后恢复 macOS 原生快捷键。") {
                Toggle("启用窗口切换器", isOn: Binding(get: { switcher.enabled }, set: { switcher.setEnabled($0) }))
                if switcher.enabled {
                    statusRow("快捷键", switcher.listenerDetail, color: switcher.listening ? .green : .orange)
                    if !switcher.listening {
                        Button("重试快捷键") { switcher.retryShortcut() }
                    }
                }
                Text("连续按 Tab 选择窗口，Shift 反向，松开 Command 或 Enter 确认，Esc 取消。请避免与 AltTab 等软件冲突。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            section("窗口范围", subtitle: "保留同一应用和其他桌面的正常窗口，过滤隐藏工具条、内部辅助窗口及没有窗口的应用。") {
                Toggle("显示最小化窗口", isOn: Binding(get: { switcher.showMinimizedWindows }, set: { switcher.setShowMinimizedWindows($0) }))
                Text("最小化窗口需要辅助功能识别；切换到该窗口时会自动恢复。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            section("窗口外观", subtitle: "窗口自动换行。超出屏幕时可以滚动查看其余窗口。") {
                Picker("卡片尺寸", selection: Binding(get: { switcher.cardSize }, set: { switcher.setCardSize($0) })) {
                    ForEach(SwitcherCardSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("显示窗口画面预览", isOn: Binding(get: { switcher.previewsEnabled }, set: { switcher.setPreviewsEnabled($0) }))
            }
            permissions
            section("诊断") {
                statusRow("输入监控", switcher.inputMonitoring ? "已授权" : "未单独授权（非必需）", color: .secondary)
                Text(switcher.windowInventoryDetail).font(.caption).foregroundStyle(.secondary)
                if let last = switcher.lastShortcut {
                    Text("已收到 Cmd+Tab：\(switcher.shortcutCount) 次 · \(last.formatted(date: .omitted, time: .standard))")
                } else { Text("尚未收到 Cmd+Tab") }
                if switcher.repairCount > 0 { Text("已恢复接管 \(switcher.repairCount) 次") }
                if !switcher.lastSwitchResult.isEmpty { Text(switcher.lastSwitchResult) }
                Button("诊断日志") {
                    ShortcutTrace.flush()
                    NSWorkspace.shared.activateFileViewerSelecting([ShortcutTrace.url])
                }
            }
        }
    }

    private var permissions: some View {
        section("系统权限与授权", subtitle: "以下状态由 macOS 检测，适用于当前运行的 EasyMacTools。") {
            permissionStatus("辅助功能", granted: switcher.trusted)
            Text("用于精确聚焦到同一应用的不同窗口，以及识别和恢复最小化窗口。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("打开辅助功能设置") { switcher.openAccessibilitySettings() }
                if !switcher.trusted {
                    Button("申请辅助功能权限") { switcher.requestAccessibility() }
                }
            }
            Divider()
            permissionStatus("屏幕录制", granted: switcher.screenRecording)
            Text("用于生成窗口预览。画面仅在切换期间保存在内存中，无音频采集。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("打开屏幕录制设置") { switcher.openScreenRecordingSettings() }
                if !switcher.screenRecording {
                    Button("申请屏幕录制权限") { switcher.requestScreenRecording() }
                }
            }
            WindowPreviewPermissionStatus(store: switcher.previews)
            Divider()
            Text(switcher.applicationPath).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            if !switcher.trusted || !switcher.screenRecording {
                if AppInfo.isAdHocSigned {
                    Text("此版本使用临时签名。重新构建后，系统可能保留旧版本的同名条目，当前版本需要重新授权。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("在系统设置中开启当前 App 的开关。如果旧版的同名条目已开启但权限未生效，请移除该条目，用「+」按上方路径添加当前 App 并开启。随后重启 EasyMacTools。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("定位当前 App") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                Button("重新检测权限") { switcher.checkPermissions() }
                if Bundle.main.bundleURL.pathExtension == "app" {
                    Button("重启 EasyMacTools") { relaunch() }
                }
            }
            if !relaunchError.isEmpty {
                Text(relaunchError).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func permissionStatus(_ title: String, granted: Bool) -> some View {
        statusRow(title, granted ? "已生效" : "当前 App 未获准", color: granted ? .green : .orange)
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
