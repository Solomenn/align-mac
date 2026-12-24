// 测试用：打开几个带大字标题的彩色窗口；开几个、有什么特别的行为，写在 Info.plist 里（见 ci/build.sh）
import Cocoa

@main
@MainActor
final class Dummy: NSObject, NSApplicationDelegate {
    static let me = Dummy()
    var windows: [NSWindow] = []
    let name = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "?"
    let count = Bundle.main.infoDictionary?["DummyCount"] as? Int ?? 1
    let mode = Bundle.main.infoDictionary?["DummyMode"] as? String ?? ""

    static func main() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.delegate = me
        NSApplication.shared.run()
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        for i in 1...count { make(i) }
        if mode == "late" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.windows[0].setFrame(NSRect(x: 300, y: 300, width: 333, height: 222), display: true) }
        }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool {
        if !f, !windows.contains(where: { $0.isMiniaturized }) { windows = []; make(1) }
        return true
    }
    func make(_ i: Int) {
        var style: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable]
        if mode == "fixed" { style.remove(.resizable) }
        let w = NSWindow(contentRect: NSRect(x: 200 + 30 * i, y: 200 + 20 * i, width: 420, height: 300), styleMask: style, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        if mode == "big" { w.minSize = NSSize(width: 700, height: 500) }
        w.title = count > 1 ? "\(name) \(i)" : name
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = (["Alpha": NSColor.systemRed, "Beta": .systemBlue, "Gamma": .systemGreen][name] ?? .systemPurple).cgColor
        let t = NSTextField(labelWithString: w.title)
        t.font = .boldSystemFont(ofSize: 44)
        t.textColor = .white
        t.frame = NSRect(x: 20, y: 20, width: 400, height: 60)
        v.addSubview(t)
        w.contentView = v
        w.makeKeyAndOrderFront(nil)
        windows.append(w)
    }
}
