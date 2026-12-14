import Foundation

@main
struct EasyMacToolsEntryPoint {
    static func main() {
        if CommandLine.arguments.count > 1 && CommandLine.arguments[1] == "--restore-native-tab" {
            NativeTabLease.restoreIfNeeded(arguments: CommandLine.arguments)
        } else if CommandLine.arguments.count > 1 && CommandLine.arguments[1] == "--diagnose-native-tab" {
            if let api = NativeTabAPI() {
                print("Native shortcut API available; states: \(api.snapshot())")
            } else {
                print("Native shortcut API unavailable")
            }
        } else if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--diagnose-screenshot" {
            ScreenshotDiagnostics.run(output: URL(fileURLWithPath: CommandLine.arguments[2]))
        } else {
            EasyMacToolsApp.main()
        }
    }
}
