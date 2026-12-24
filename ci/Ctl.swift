// 测试用：
//   Ctl find 说明文字      在 AlignMac 的面板和菜单栏图标里找到这个按钮，打印中心点 "x y"；找不到打印 none
//   Ctl tree              打印 AlignMac 面板里所有带说明文字的东西
//   Ctl list              打印测试程序的窗口，从最前到最后，每行 "标题 x y 宽 高"
//   Ctl visible           打印主屏幕可用区域 "x y 宽 高"（左上角为原点）
//   Ctl set 标题 x y 宽 高 / raise 标题 / minimize 标题 / hide 标题 / close 标题
import Cocoa

@main
enum Main {
    static func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
    }
    static func frame(_ e: AXUIElement) -> CGRect {
        var r = CGRect.zero
        if let p = get(e, kAXPositionAttribute) { AXValueGetValue(p as! AXValue, .cgPoint, &r.origin) }
        if let s = get(e, kAXSizeAttribute) { AXValueGetValue(s as! AXValue, .cgSize, &r.size) }
        return r
    }
    static func walk(_ e: AXUIElement, _ depth: Int, _ see: (AXUIElement, String) -> Bool) -> Bool {
        let label = (get(e, kAXDescriptionAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 } ?? get(e, kAXTitleAttribute) as? String ?? get(e, kAXValueAttribute) as? String ?? ""
        if see(e, label) { return true }
        if depth > 12 { return false }
        for c in get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] where walk(c, depth + 1, see) { return true }
        return false
    }
    @MainActor static func main() {
        let a = CommandLine.arguments
        func app(_ id: String) -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
        switch a[1] {
        case "visible":
            let s = NSScreen.screens[0], v = s.visibleFrame
            print(Int(v.minX), Int(s.frame.height - v.maxY), Int(v.width), Int(v.height))
        case "list":
            for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] {
                guard w[kCGWindowLayer as String] as? Int == 0, let o = w[kCGWindowOwnerName as String] as? String, ["Alpha", "Beta", "Gamma", "Delta"].contains(o),
                      let b = w[kCGWindowBounds as String] as? [String: Any], let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { continue }
                print((w[kCGWindowName as String] as? String ?? o).replacingOccurrences(of: " ", with: ""), Int(r.minX), Int(r.minY), Int(r.width), Int(r.height))
            }
        case "find", "tree":
            guard let p = app("com.solomenn.alignmac") else { print("none"); return }
            let e = AXUIElementCreateApplication(p.processIdentifier)
            var roots = get(e, kAXWindowsAttribute) as? [AXUIElement] ?? []
            if let m = get(e, "AXExtrasMenuBar") { roots.append(m as! AXUIElement) }
            for r in roots {
                let hit = walk(r, 0) { e, label in
                    let f = frame(e)
                    if a[1] == "tree" { if !label.isEmpty { print(label, f) }; return false }
                    guard label == a[2], f.width > 0 else { return false }
                    print(Int(f.midX), Int(f.midY))
                    return true
                }
                if hit { return }
            }
            if a[1] == "find" { print("none") }
        case "app":     // Ctl app 程序编号：打印这个程序第一个窗口的 "x y 宽 高"；后面再写 x y 宽 高 就先挪过去
            guard let p = app(a[2]) else { print("none"); return }
            guard let w = (get(AXUIElementCreateApplication(p.processIdentifier), kAXWindowsAttribute) as? [AXUIElement])?.first(where: { get($0, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole }) else { print("none"); return }
            if a.count > 6 {
                var o = CGPoint(x: Double(a[3])!, y: Double(a[4])!), s = CGSize(width: Double(a[5])!, height: Double(a[6])!)
                AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &o)!)
                AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!)
            }
            let f = frame(w)
            print(Int(f.minX), Int(f.minY), Int(f.width), Int(f.height))
        default:
            for n in ["Alpha", "Beta", "Gamma", "Delta"] {
                guard let p = app("com.solomenn.dummy." + n) else { continue }
                let e = AXUIElementCreateApplication(p.processIdentifier)
                for w in get(e, kAXWindowsAttribute) as? [AXUIElement] ?? [] where get(w, kAXTitleAttribute) as? String == a[2] {
                    switch a[1] {
                    case "raise":
                        AXUIElementSetAttributeValue(e, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                        AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
                        AXUIElementPerformAction(w, kAXRaiseAction as CFString)
                    case "minimize": AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                    case "hide": p.hide(); usleep(300_000)
                    case "close": if let b = get(w, kAXCloseButtonAttribute) { AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString) }
                    default:
                        var o = CGPoint(x: Double(a[3])!, y: Double(a[4])!), s = CGSize(width: Double(a[5])!, height: Double(a[6])!)
                        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &o)!)
                        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!)
                    }
                    return
                }
            }
            print("not found")
        }
    }
}
