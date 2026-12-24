// AlignMac：记住一整套窗口的位置和大小，点一下全部摆回去；也能把当前窗口摆成半屏、四分之一屏、三分之一屏等
// 整个程序都在这一个文件里：
//   Layout、SavedWindow、SavedScreen  存进硬盘的数据
//   Store                             读写 ~/Library/Application Support/AlignMac/layouts.json
//   snapshot()                        把屏幕上现在的窗口记成一个布局
//   WindowTabs                        整组一起摆 WindowTabs 合成一组的窗口
//   Restorer                          照一个布局把窗口摆回去
//   Place、adjust()                   把当前窗口摆成半屏、三分之一屏等
//   Motion、Glide                     动画：淡入淡出、按下缩小、窗口挪动时滑过去的影子
//   Zones                             按住 fn 出现虚线框，把窗口拖进去松手，窗口就变成那个框的位置和大小
//   CardView、PlaceButton、Panel      点菜单栏图标弹出来的面板
//   AppDelegate                       菜单栏图标、快捷键 ⌃⌥L、启动
// 文件里窗口的位置一律以主屏幕左上角为原点，往下为正（和系统的辅助功能接口一致）
import Carbon.HIToolbox
import Cocoa
import ServiceManagement

// 系统没有公开的接口：从辅助功能的窗口对象拿到窗口编号
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

func log(_ text: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/AlignMac.log")
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
    // 日志超过 1 MB → 清空重写
    if let n = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, n > 1_000_000 { try? FileManager.default.removeItem(at: url) }
    if let h = try? FileHandle(forWritingTo: url) {
        h.seekToEndOfFile()
        h.write(Data(line.utf8))
        try? h.close()
    } else {
        try? Data(line.utf8).write(to: url)
    }
}

// 有没有"辅助功能"权限
//   测试时设了环境变量 ALIGNMAC_TEST_TRUST=某个路径 → 这个路径上有文件才算有权限，用来模拟用户在系统设置里打开开关
//   平时没有这个环境变量 → 问系统
func trusted() -> Bool {
    if let p = ProcessInfo.processInfo.environment["ALIGNMAC_TEST_TRUST"] { return FileManager.default.fileExists(atPath: p) }
    return AXIsProcessTrusted()
}

// MARK: - 屏幕

func primaryHeight() -> CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

// 左下角为原点的矩形和左上角为原点的矩形互相换算（两个方向的算式相同）
func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: primaryHeight() - r.maxY, width: r.width, height: r.height) }

extension NSScreen {
    // 显示器的固定编号：拔掉再插上还是同一个
    var uuid: String {
        guard let n = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let u = CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, u) as String
    }
}

func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
    let i = a.intersection(b)
    return i.isNull ? 0 : i.width * i.height
}

// 窗口 f 大半在哪个屏幕上；哪个屏幕都不沾时是主屏幕
func screen(of f: CGRect) -> NSScreen? {
    let best = NSScreen.screens.max { overlap(flip($0.frame), f) < overlap(flip($1.frame), f) }
    return best.flatMap { overlap(flip($0.frame), f) > 0 ? $0 : nil } ?? NSScreen.screens.first
}

// MARK: - 存进硬盘的数据

struct SavedScreen: Codable, Equatable {
    var uuid: String
    var frame: CGRect
}

struct SavedWindow: Codable {
    var bundle: String      // 程序编号，例如 com.apple.Safari
    var title: String
    var windowID: UInt32    // 窗口编号：窗口一直没关时，靠它认出是同一个窗口
    var pid: Int32
    var frame: CGRect
    var screen: SavedScreen
}

struct Layout: Codable {
    var id = UUID()
    var name: String
    var windows: [SavedWindow]      // 从最前面的窗口排到最后面的窗口
}

// 用户做过的一步，⌘Z 用
enum Step {
    case layouts([Layout], current: String?)    // 保存、更新、改名、删除了布局：改之前的全部布局，和当时的当前布局
    case windows([SavedWindow], minimized: [Live], hidden: [NSRunningApplication])  // 挪了窗口：挪之前每个窗口的位置和大小、哪些窗口是最小化的、哪些程序是隐藏的
}

@MainActor
final class Store {
    private let url: URL
    private(set) var layouts: [Layout] = []
    private var history: [Step] = []        // 用户做过的每一步，最后做的在最后面

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AlignMac")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("layouts.json")
        guard let data = try? Data(contentsOf: url) else { return }
        do {
            layouts = try JSONDecoder().decode([Layout].self, from: data)
        } catch {
            // 文件读不懂 → 改名留着，不覆盖掉
            log("layouts.json unreadable: \(error)")
            try? FileManager.default.moveItem(at: url, to: dir.appendingPathComponent("layouts-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    func change(_ edit: (inout [Layout]) -> Void) {
        history.append(.layouts(layouts, current: UserDefaults.standard.string(forKey: "currentLayout")))
        edit(&layouts)
        write()
    }

    // 挪窗口之前调用，记下窗口原来的样子
    func willMove(_ windows: [SavedWindow], minimized: [Live] = [], hidden: [NSRunningApplication] = []) {
        history.append(.windows(windows, minimized: minimized, hidden: hidden))
    }

    // 撤销最后做的那一步：是改布局 → 在这里改回去；是挪窗口 → 返回窗口原来的样子，由 Panel 挪回去；没有可撤销的 → nil
    func undo() -> Step? {
        guard let last = history.popLast() else { return nil }
        if case .layouts(let old, let current) = last {
            layouts = old
            UserDefaults.standard.set(current, forKey: "currentLayout")
            write()
        }
        return last
    }

    private func write() {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try e.encode(layouts).write(to: url, options: .atomic) } catch { log("save failed: \(error)") }
    }

    // 当前布局：最近一次保存、更新或恢复的那个；按住 fn 时照它画虚线框。它被删掉了 → 用最后一个布局；一个布局都没有 → nil
    var current: Layout? {
        let id = UserDefaults.standard.string(forKey: "currentLayout")
        return layouts.first { $0.id.uuidString == id } ?? layouts.last
    }
    func setCurrent(_ id: UUID) { UserDefaults.standard.set(id.uuidString, forKey: "currentLayout") }

    // 新布局的默认名字："布局 1"、"布局 2"……取第一个没用过的
    func freshName() -> String {
        var n = 1
        while layouts.contains(where: { $0.name == "布局 \(n)" }) { n += 1 }
        return "布局 \(n)"
    }
}

// MARK: - 辅助功能接口：读窗口、挪窗口

func axValue(_ e: AXUIElement, _ attr: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v : nil
}

func axFrame(_ e: AXUIElement) -> CGRect? {
    guard let p = axValue(e, kAXPositionAttribute), let s = axValue(e, kAXSizeAttribute) else { return nil }
    var r = CGRect.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &r.origin)
    AXValueGetValue(s as! AXValue, .cgSize, &r.size)
    return r
}

func axApp(_ pid: pid_t) -> AXUIElement {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1)      // 程序卡死时最多等 1 秒
    return app
}

// 把窗口挪到 r、改成 r 那么大
//   先挪再改大小再挪一次：窗口还在小屏幕上时，系统不让它变得比那个屏幕大；改完大小后位置又可能被系统推开
func axSetFrame(_ e: AXUIElement, pid: pid_t, _ r: CGRect) {
    var origin = r.origin
    var size = r.size
    guard let p = AXValueCreate(.cgPoint, &origin), let s = AXValueCreate(.cgSize, &size) else { return }
    // 有的程序（例如 Chrome）打开了"增强界面"，挪窗口会带动画、停在半路 → 先关掉，挪完再打开
    let app = axApp(pid)
    let enhanced = axValue(app, "AXEnhancedUserInterface") as? Bool == true
    if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
    AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, p)
    AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, s)
    AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, p)
    if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
}

struct Live {
    let element: AXUIElement
    let id: CGWindowID
    let pid: pid_t
    var title: String { axValue(element, kAXTitleAttribute) as? String ?? "" }
}

func move(_ w: Live, _ r: CGRect) { axSetFrame(w.element, pid: w.pid, r) }

// 一个程序现在的普通窗口（菜单、弹出框、全屏的窗口不算；最小化的算）
//   程序卡死了，等 1 秒没回答 → 当成没有窗口，2 秒内不再问它，免得每问一次都卡 1 秒
@MainActor var stuckUntil: [pid_t: Date] = [:]
@MainActor
func liveWindows(_ pid: pid_t) -> [Live] {
    if let t = stuckUntil[pid], Date() < t { return [] }
    var v: CFTypeRef?
    let answer = AXUIElementCopyAttributeValue(axApp(pid), kAXWindowsAttribute as CFString, &v)
    stuckUntil[pid] = answer == .cannotComplete ? Date().addingTimeInterval(2) : nil
    guard answer == .success, let list = v as? [AXUIElement] else { return [] }
    return list.compactMap { e in
        var id: CGWindowID = 0
        guard _AXUIElementGetWindow(e, &id) == .success,
              axValue(e, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole || axValue(e, kAXMinimizedAttribute) as? Bool == true,
              axValue(e, "AXFullScreen") as? Bool != true else { return nil }
        return Live(element: e, id: id, pid: pid)
    }
}

// 屏幕上现在看得到的窗口（被别的窗口挡住的也算），从最前面排到最后面
func onScreen() -> [(id: CGWindowID, pid: pid_t)] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { w in
        guard w[kCGWindowLayer as String] as? Int == 0, let id = w[kCGWindowNumber as String] as? CGWindowID,
              let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
              w[kCGWindowOwnerName as String] as? String != "WindowTabs" else { return nil }     // WindowTabs 的标签栏也是窗口，不算
        return (id, pid)
    }
}

// 把一个窗口记下来；frame 是它的位置和大小
func saved(_ w: Live, _ frame: CGRect) -> SavedWindow? {
    guard let s = screen(of: frame), let bundle = NSRunningApplication(processIdentifier: w.pid)?.bundleIdentifier else { return nil }
    return SavedWindow(bundle: bundle, title: w.title, windowID: w.id, pid: w.pid, frame: frame, screen: SavedScreen(uuid: s.uuid, frame: flip(s.frame)))
}

// 把屏幕上现在的窗口记下来
@MainActor
func snapshot() -> [SavedWindow] {
    let order = onScreen()
    var live: [CGWindowID: Live] = [:]
    for pid in Set(order.map { $0.pid }) { for w in liveWindows(pid) { live[w.id] = w } }
    return order.compactMap { o in
        guard let w = live[o.id], let f = axFrame(w.element) else { return nil }
        return saved(w, f)
    }
}

// MARK: - WindowTabs 合成一组的窗口

// WindowTabs 给每一组窗口记着一个位置和大小，只有用户用鼠标改了组里最前面的窗口，才让整组跟着变；
//   别的程序直接挪组里的窗口，WindowTabs 会把后面的窗口拉回原来的位置
// 所以摆一组窗口时按顺序做：
//   1. 把组里最前面的窗口提到所有窗口前面
//   2. 在这个窗口上盖一个看不见的小方块（AlignMac 自己的窗口），鼠标点小方块一下，再回到原处
//      → WindowTabs 认为用户刚按过这个窗口；点击落在小方块上，窗口里的内容收不到
//   3. 把这个窗口摆到新位置 → WindowTabs 把整组都摆到新位置、变成新大小
@MainActor var coverClickedAt = Date.distantPast      // 上次点小方块的时间

@MainActor
enum WindowTabs {
    // 现在的每一组窗口（窗口编号），只算在屏幕上的、凑够 2 个的；没开 WindowTabs 时是空的
    static func groups() -> [[CGWindowID]] {
        let app = "com.solomenn.windowtabs"
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty else { return [] }
        CFPreferencesAppSynchronize(app as CFString)
        let saved = CFPreferencesCopyAppValue("savedGroups" as CFString, app as CFString) as? [[Int]] ?? []
        let shown = Set(onScreen().map { $0.id })
        return saved.map { $0.map { CGWindowID($0) }.filter { shown.contains($0) } }.filter { $0.count > 1 }
    }

    // 窗口 id 现在在哪、多大
    static func frame(_ id: CGWindowID) -> CGRect? {
        guard let w = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
              let b = w[kCGWindowBounds as String] as? [String: Any] else { return nil }
        return CGRect(dictionaryRepresentation: b as CFDictionary)
    }

    // 组里的窗口 members 都和 f 一样大、在同一个位置？
    static func together(_ members: [CGWindowID], _ f: CGRect) -> Bool { members.allSatisfy { frame($0).map { near($0, f) } ?? true } }

    private static let cover: NSPanel = {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 24, height: 24), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        p.isOpaque = false
        p.backgroundColor = NSColor(white: 0.5, alpha: 0.02)     // 完全透明的窗口收不到点击，留一点点颜色
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return p
    }()

    static func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    // 整组摆到 r；front 是组里最前面的窗口。没摆成就再来，最多 3 次
    static func move(_ front: Live, _ members: [CGWindowID], to r: CGRect) async {
        for _ in 0..<3 {
            // 用户正按着鼠标 → 等松开
            while NSEvent.pressedMouseButtons != 0 { await pause(0.1) }
            if onScreen().first?.id != front.id {
                AXUIElementSetAttributeValue(axApp(front.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                AXUIElementSetAttributeValue(front.element, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(front.element, kAXRaiseAction as CFString)
                await pause(0.3)     // WindowTabs 每 0.1 秒看一次哪个窗口在最前面
            }
            guard let f = axFrame(front.element), let s = screen(of: f) else { return }
            let seen = f.intersection(flip(s.frame))
            // 窗口整个在屏幕外面，没有地方可以点 → 只挪这个窗口
            if seen.isNull || seen.isEmpty { axSetFrame(front.element, pid: front.pid, r); return }
            let p = CGPoint(x: seen.midX, y: seen.midY)
            cover.setFrameOrigin(NSPoint(x: p.x - 12, y: primaryHeight() - p.y - 12))
            cover.orderFrontRegardless()
            await pause(0.05)
            let back = CGEvent(source: nil)?.location ?? p
            for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
                e?.flags = []
                e?.post(tap: .cghidEventTap)
            }
            coverClickedAt = Date()
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: back, mouseButton: .left)?.post(tap: .cghidEventTap)
            await pause(0.08)
            cover.orderOut(nil)
            // 最前面的窗口已经在 r 了，但后面的没跟上 → 先挪开一点再挪回来，WindowTabs 要看到窗口变了才动
            if near(f, r) {
                axSetFrame(front.element, pid: front.pid, CGRect(x: r.minX, y: r.minY + 20, width: r.width, height: r.height - 20))
                await pause(0.12)
            }
            axSetFrame(front.element, pid: front.pid, r)
            await pause(0.3)
            if let now = axFrame(front.element), abs(now.minX - r.minX) < 3, abs(now.width - r.width) < 3, together(members, now) { return }
        }
        log("WindowTabs group of \(front.title) did not follow")
    }
}

// MARK: - 动画

@MainActor
enum Motion {
    // 用户在系统设置里打开了"减弱动态效果"：只淡入淡出，不移动、不缩放
    //   测试时设了环境变量 ALIGNMAC_TEST_MOTION → 不管系统设置，动画照常播（测试机默认打开了"减弱动态效果"）
    static let forced = ProcessInfo.processInfo.environment["ALIGNMAC_TEST_MOTION"] != nil
    static var reduced: Bool { !forced && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static let ease = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)     // 开头快，收尾慢

    // 在 seconds 秒里，把 body 里用 animator() 改的东西平滑地变过去，变完执行 done
    static func run(_ seconds: Double, _ body: () -> Void, done: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = seconds
            c.timingFunction = ease
            c.allowsImplicitAnimation = false
            body()
        }, completionHandler: { MainActor.assumeIsolated { done() } })
    }

    // 以图层中心为准缩放 k 倍
    static func scale(_ l: CALayer, _ k: CGFloat) -> CATransform3D {
        let x = (0.5 - l.anchorPoint.x) * l.bounds.width, y = (0.5 - l.anchorPoint.y) * l.bounds.height
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), k, k, 1), -x, -y, 0)
    }

    // 带一点弹性的动画：图层的 key 这个属性从 from 变到 to
    static func spring(_ key: String, from: Any?, to: Any?, seconds: Double = 0.35) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: key)
        a.stiffness = pow(2 * .pi / seconds, 2)
        a.damping = 4 * .pi * (1 - 0.18) / seconds      // 0.18 是弹多少：0 完全不弹，1 一直弹
        a.fromValue = from
        a.toValue = to
        a.duration = a.settlingDuration
        return a
    }

    static func mix(_ a: NSColor, _ b: NSColor, _ k: CGFloat) -> NSColor {
        guard k > 0, let x = a.usingColorSpace(.sRGB), let y = b.usingColorSpace(.sRGB) else { return a }
        return x.blended(withFraction: min(1, k), of: y) ?? b
    }
}

// 窗口挪动时的影子：一块半透明的圆角矩形，从窗口原来的位置滑到新位置，滑到了就淡掉
//   窗口是别的程序的，没法让它每一帧都平滑地挪；影子由 AlignMac 自己画，不会卡
@MainActor
enum Glide {
    static let lead = 0.09      // 影子先走这么多秒，窗口再挪过去

    // moves：每个窗口从哪里到哪里，左上角为原点。位置大小没变的不画
    static func show(_ moves: [(from: CGRect, to: CGRect)]) {
        let moves = moves.filter { !near($0.from, $0.to) }
        guard !Motion.reduced, !moves.isEmpty else { return }
        for s in NSScreen.screens where moves.contains(where: { flip(s.frame).intersects($0.from) || flip(s.frame).intersects($0.to) }) {
            let p = overlay(s)
            guard let root = p.contentView?.layer else { continue }
            for m in moves {
                let a = flip(m.from).offsetBy(dx: -s.frame.minX, dy: -s.frame.minY), b = flip(m.to).offsetBy(dx: -s.frame.minX, dy: -s.frame.minY)
                let l = CALayer()
                l.frame = b
                l.cornerRadius = 12
                l.cornerCurve = .continuous
                l.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
                l.borderColor = NSColor.white.withAlphaComponent(0.65).cgColor
                l.borderWidth = 1.5
                l.shadowOpacity = 0.3
                l.shadowRadius = 18
                l.shadowOffset = CGSize(width: 0, height: -6)
                l.opacity = 0
                root.addSublayer(l)
                l.add(Motion.spring("position", from: CGPoint(x: a.midX, y: a.midY), to: CGPoint(x: b.midX, y: b.midY), seconds: 0.3), forKey: "position")
                l.add(Motion.spring("bounds.size", from: a.size, to: b.size, seconds: 0.3), forKey: "size")
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0, 1, 1, 0]
                fade.keyTimes = [0, 0.12, 0.5, 1]
                fade.duration = 0.5
                l.add(fade, forKey: "opacity")
            }
            p.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { MainActor.assumeIsolated { p.orderOut(nil) } }
        }
    }

    // 盖住屏幕 s 的透明窗口，鼠标点得穿
    static func overlay(_ s: NSScreen) -> NSPanel {
        let p = NSPanel(contentRect: s.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: s.frame.size))
        v.wantsLayer = true
        p.contentView = v
        p.setFrame(s.frame, display: true)
        return p
    }
}

// MARK: - 屏幕上的一句提示

// 在屏幕下方显示一句话，鼠标点得穿；seconds 秒后自己消失，seconds 是 nil 时一直显示到调用 hide()
@MainActor
enum Hint {
    private static var panel: NSPanel?
    private static var count = 0

    static func show(_ text: String, seconds: Double?) {
        hide()
        let t = NSTextField(wrappingLabelWithString: text)
        t.font = .systemFont(ofSize: 14, weight: .medium)
        t.alignment = .center
        t.isSelectable = false
        t.preferredMaxLayoutWidth = 480
        let size = t.fittingSize
        let box = NSRect(x: 0, y: 0, width: ceil(size.width) + 40, height: ceil(size.height) + 24)
        let back = NSVisualEffectView(frame: box)
        back.material = .popover
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 14
        back.layer?.masksToBounds = true
        t.frame = box.insetBy(dx: 20, dy: 12)
        back.addSubview(t)
        let p = NSPanel(contentRect: box, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = back
        let s = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.screens.first
        let v = s?.visibleFrame ?? .zero
        let at = NSPoint(x: v.midX - box.width / 2, y: v.minY + 60)
        p.setFrameOrigin(NSPoint(x: at.x, y: at.y - (Motion.reduced ? 0 : 10)))
        p.alphaValue = 0
        p.orderFrontRegardless()
        Motion.run(0.25) {
            p.animator().alphaValue = 1
            p.animator().setFrame(NSRect(origin: at, size: box.size), display: true)
        }
        panel = p
        guard let seconds else { return }
        let me = count
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { if me == count { hide() } } }
    }

    static func hide() {
        count += 1
        guard let p = panel else { return }
        panel = nil
        Motion.run(0.15, { p.animator().alphaValue = 0 }, done: { p.orderOut(nil) })
    }
}

// MARK: - 照布局把窗口摆回去

// 记下的窗口现在该摆在哪里：
//   记下时的那个显示器还在 → 摆在那个显示器上；不在（例如外接显示器拔了）→ 摆在主屏幕上
//   显示器大小和记下时一样 → 位置和大小照原样；不一样 → 按比例缩放
func target(of w: SavedWindow) -> CGRect {
    let old = w.screen.frame
    guard let s = NSScreen.screens.first(where: { $0.uuid == w.screen.uuid }) ?? NSScreen.screens.first, old.width > 0, old.height > 0 else { return w.frame }
    let new = flip(s.frame)
    let kx = new.width / old.width, ky = new.height / old.height
    return CGRect(x: new.minX + (w.frame.minX - old.minX) * kx, y: new.minY + (w.frame.minY - old.minY) * ky,
                  width: w.frame.width * kx, height: w.frame.height * ky).integral
}

func near(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
}

@MainActor
final class Restorer {
    struct Job {
        let saved: SavedWindow
        let target: CGRect
        var live: Live?     // 找到的窗口；还没找到时是 nil
    }
    private var run = 0     // 第几次恢复；又点了一个布局时，上一次没做完的就停下
    private var jobs: [Job] = []
    private var opened: [String: Date?] = [:]   // 这次替用户打开的程序 → 它第一次露出窗口的时间
    private var started = Date()
    private var unhidden: Set<String> = []  // 这次从隐藏变回显示的程序
    private var undoing = false         // 这次是 ⌘Z 把窗口挪回去：不打开程序，也不提示少了窗口
    private var missing: [String] = []  // 布局里有、现在找不到的窗口的名字

    // 一次恢复按顺序做：
    //   1. 布局里的程序没开，或者开着但一个窗口都没有？→ 打开它；被隐藏了？→ 让它显示
    //   2. 找到布局里每个窗口对应的是现在哪个窗口，摆回去；刚打开的程序最多等 20 秒
    //   3. 摆完后再检查几遍，没摆到位的再摆一次（有的程序打开后会自己改窗口大小）
    //   4. WindowTabs 合成一组的窗口整组摆：摆到布局里这一组最前面那个窗口的位置和大小
    //   5. 按布局里的前后顺序叠好
    // 布局里没有的窗口不动
    // 布局里有的窗口现在找不到（例如关掉了，程序还开着）→ 最后提示是哪几个
    func start(_ layout: Layout) {
        undoing = false
        begin(layout)
    }

    // ⌘Z：把窗口挪回 windows 记着的位置，再把原来最小化的窗口、隐藏的程序放回原样；已经关掉的窗口不管
    func putBack(_ windows: [SavedWindow], minimized: [Live], hidden: [NSRunningApplication]) {
        undoing = true
        begin(Layout(name: "undo", windows: windows))
        for w in minimized { AXUIElementSetAttributeValue(w.element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
        for a in hidden { a.hide() }
    }

    private func begin(_ layout: Layout) {
        run += 1
        missing = []
        unhidden = []
        Hint.hide()
        started = Date()
        opened = [:]
        jobs = layout.windows.map { Job(saved: $0, target: target(of: $0), live: nil) }
        log("restore \(layout.name): \(jobs.count) windows")
        for bundle in Set(jobs.map { $0.saved.bundle }) {
            let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
            if let app, app.isHidden {
                unhidden.insert(bundle)
                app.unhide()
                AXUIElementSetAttributeValue(axApp(app.processIdentifier), kAXHiddenAttribute as CFString, kCFBooleanFalse)
            }
            if let app, !liveWindows(app.processIdentifier).isEmpty { continue }
            if undoing { jobs.removeAll { $0.saved.bundle == bundle }; continue }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
                missing += jobs.filter { $0.saved.bundle == bundle }.map { name($0.saved) }
                log("\(bundle) is not installed any more")
                jobs.removeAll { $0.saved.bundle == bundle }
                continue
            }
            opened[bundle] = .some(nil)
            let c = NSWorkspace.OpenConfiguration()
            c.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: c) { _, error in
                if let error { log("open \(bundle) failed: \(error.localizedDescription)") }
            }
        }
        place(run, raised: false)
    }

    private func after(_ s: Double, _ me: Int, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { if me == self.run { work() } } }
    }

    private func place(_ me: Int, raised: Bool) {
        var waiting = false
        for bundle in Set(jobs.filter { $0.live == nil }.map { $0.saved.bundle }) {
            var live: [Live] = []
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) { live += liveWindows(app.processIdentifier) }
            let need = jobs.filter { $0.saved.bundle == bundle }.count
            if let first = opened[bundle] {
                // 刚打开的程序：窗口还没到齐就接着等；露出第一个窗口 2 秒后还不够，就按现有的摆
                if first == nil, !live.isEmpty { opened[bundle] = .some(Date()) }
                let shown = (opened[bundle] ?? nil).map { Date().timeIntervalSince($0) }
                if live.count < need, shown ?? 0 < 2, Date().timeIntervalSince(started) < 20 { waiting = true; continue }
            }
            // 一直开着的程序，刚从隐藏变回显示，或者卡住没回答 → 窗口可能还没列全，最多等 3 秒
            // 一直开着、也正常回答了 → 不等，缺的窗口就是关掉了
            else if live.count < need, unhidden.contains(bundle) || live.isEmpty, Date().timeIntervalSince(started) < 3 {
                waiting = true
                if live.isEmpty { continue }
                match(bundle, live, final: false)
                continue
            }
            match(bundle, live, final: true)
        }
        // 先把现在就有的窗口叠好，不等刚打开的程序
        if !raised { fix(me, tries: 2); arrange(me) }
        if waiting { after(0.25, me) { self.place(me, raised: true) }; return }
        if !missing.isEmpty, !undoing { Hint.show("没找到这些窗口：" + missing.joined(separator: "、"), seconds: 4) }
        if raised {
            fix(me, tries: 10)
            // 等程序打开的这段时间里，用户已经点了鼠标或按了键盘 → 窗口的前后顺序不再动，免得打断用户
            let typed = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < Date().timeIntervalSince(started) - 0.5
            if !typed, !userClicked(started.addingTimeInterval(0.5)) { arrange(me) }
        }
    }

    // 提示里怎么称呼一个窗口：有标题用标题，没有就用程序的名字
    private func name(_ w: SavedWindow) -> String {
        if !w.title.isEmpty { return w.title }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: w.bundle).map { FileManager.default.displayName(atPath: $0.path) } ?? w.bundle
    }

    // 布局里 bundle 这个程序的每个窗口，对应现在的哪个窗口？依次按：
    //   窗口编号一样（窗口一直没关过）→ 标题一样 → 剩下的按前后顺序一个对一个
    //   final 是 false：窗口还没列全 → 只认编号或标题一样的，其余的下次再找
    //   例：记下时 Safari 有"新闻""邮箱"两个窗口，重开 Safari 后先认标题是"新闻"的，剩下那个窗口就当成"邮箱"
    private func match(_ bundle: String, _ all: [Live], final: Bool) {
        let z = Dictionary(uniqueKeysWithValues: onScreen().enumerated().map { ($1.id, $0) })
        var free = all.filter { w in !jobs.contains { $0.live?.id == w.id } }.sorted { z[$0.id] ?? .max < z[$1.id] ?? .max }
        let grouped = Set(WindowTabs.groups().flatMap { $0 })    // 合成一组的窗口不单独摆，由 arrange 整组摆
        let todo = jobs.indices.filter { jobs[$0].saved.bundle == bundle && jobs[$0].live == nil }
        func take(_ i: Int, _ same: (Live) -> Bool) {
            guard jobs[i].live == nil, let k = free.firstIndex(where: same) else { return }
            jobs[i].live = free.remove(at: k)
        }
        for i in todo { take(i) { $0.id == self.jobs[i].saved.windowID && $0.pid == self.jobs[i].saved.pid } }
        for i in todo where !jobs[i].saved.title.isEmpty { take(i) { $0.title == self.jobs[i].saved.title } }
        if !undoing, final { for i in todo { take(i) { _ in true } } }     // ⌘Z 只挪原来那些窗口
        for i in todo {
            guard let w = jobs[i].live else {
                if !final { continue }
                log("no window for \(bundle) \(jobs[i].saved.title)")
                missing.append(name(jobs[i].saved))
                continue
            }
            if axValue(w.element, kAXMinimizedAttribute) as? Bool == true {
                AXUIElementSetAttributeValue(w.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            if !grouped.contains(w.id) { move(w, jobs[i].target) }
        }
        // 窗口比记下时少的，摆不了，不再找
        if final { jobs.removeAll { $0.saved.bundle == bundle && $0.live == nil } }
    }

    // 每半秒检查一遍，一共 tries 遍：没摆到位的再摆一次
    //   刚打开的程序查 10 遍（5 秒）：有的程序打开一两秒后会自己改窗口大小
    //   这期间用户按过鼠标 → 不再纠正，免得和用户抢窗口
    private func fix(_ me: Int, tries: Int, since: Date = Date()) {
        after(0.5, me) {
            if self.userClicked(since) { return }
            let grouped = Set(WindowTabs.groups().flatMap { $0 })
            for j in self.jobs {
                guard let w = j.live, !grouped.contains(w.id), let f = axFrame(w.element), !near(f, j.target) else { continue }
                move(w, j.target)
            }
            if tries > 1 { self.fix(me, tries: tries - 1, since: since) }
        }
    }

    // 从 time 到现在，用户按过鼠标吗？AlignMac 自己点小方块的那一下不算
    private func userClicked(_ time: Date) -> Bool {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown) < Date().timeIntervalSince(time)
            && Date().timeIntervalSince(coverClickedAt) > CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown) + 0.2
    }

    // 先整组摆 WindowTabs 合成一组的窗口，再按前后顺序叠好
    //   刚显示出来的窗口要过一会儿才回到组里，所以等 0.4 秒再看有哪些组；叠好 1 秒后再看一遍，没到位的组再摆一次
    private func arrange(_ me: Int) {
        Task { @MainActor in
            for wait in [0.4, 1.0] {
                await WindowTabs.pause(wait)
                guard me == self.run else { return }
                for members in WindowTabs.groups() {
                    guard let j = self.jobs.first(where: { $0.live.map { members.contains($0.id) } ?? false }), let front = j.live else { continue }
                    if WindowTabs.together(members, j.target) { continue }
                    await WindowTabs.move(front, members, to: j.target)
                    guard me == self.run else { return }
                }
                self.raise(me)
            }
        }
    }

    // 把布局里的窗口按记下的前后顺序叠好：从最后面的开始，一个个提到最前面
    //   现在的顺序已经对了（布局里的窗口在最上面，前后也一致）→ 什么都不做，免得窗口闪
    private func raise(_ me: Int) {
        after(0.15, me) {
            let want = self.jobs.compactMap { $0.live }
            let now = onScreen().map { $0.id }
            if Array(now.prefix(want.count)) == want.map({ $0.id }) { return }
            self.raise(me, want.reversed())
        }
    }

    private func raise(_ me: Int, _ rest: [Live]) {
        guard let w = rest.first else { return }
        AXUIElementSetAttributeValue(axApp(w.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(w.element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(w.element, kAXRaiseAction as CFString)
        after(0.06, me) { self.raise(me, Array(rest.dropFirst())) }
    }
}

// MARK: - 调整当前窗口

// 一种摆法：占屏幕可用区域（除去菜单栏和程序坞）的哪一块，用 0 到 1 的比例表示，左上角为原点；unit 是 nil 表示大小不变、挪到正中
struct Place {
    let name: String
    let unit: CGRect?
    static let rows: [[Place]] = [
        [.init("左半边", 0, 0, 1 / 2, 1), .init("右半边", 1 / 2, 0, 1 / 2, 1), .init("上半边", 0, 0, 1, 1 / 2), .init("下半边", 0, 1 / 2, 1, 1 / 2),
         .init("左上角", 0, 0, 1 / 2, 1 / 2), .init("右上角", 1 / 2, 0, 1 / 2, 1 / 2), .init("左下角", 0, 1 / 2, 1 / 2, 1 / 2), .init("右下角", 1 / 2, 1 / 2, 1 / 2, 1 / 2)],
        [.init("左边三分之一", 0, 0, 1 / 3, 1), .init("中间三分之一", 1 / 3, 0, 1 / 3, 1), .init("右边三分之一", 2 / 3, 0, 1 / 3, 1),
         .init("左边三分之二", 0, 0, 2 / 3, 1), .init("右边三分之二", 1 / 3, 0, 2 / 3, 1), .init("铺满", 0, 0, 1, 1), .init(name: "居中，大小不变", unit: nil)],
    ]
    init(name: String, unit: CGRect?) { self.name = name; self.unit = unit }
    init(_ name: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { self.init(name: name, unit: CGRect(x: x, y: y, width: w, height: h)) }
}

// 程序 app 的当前窗口
func focusedWindow(_ app: NSRunningApplication?) -> Live? {
    guard let app, let v = axValue(axApp(app.processIdentifier), kAXFocusedWindowAttribute) ?? axValue(axApp(app.processIdentifier), kAXMainWindowAttribute),
          CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    var id: CGWindowID = 0
    let e = v as! AXUIElement
    guard _AXUIElementGetWindow(e, &id) == .success, axValue(e, "AXFullScreen") as? Bool != true else { return nil }
    return Live(element: e, id: id, pid: app.processIdentifier)
}

@MainActor var adjustCount = 0

// 摆好以后 0.3 秒、0.7 秒各看一次：左边、宽度、底边不是刚摆好的样子 → 再摆一次
//   例：AlignMac 刚挪完位置、还没改大小时，WindowTabs 为了放标签把窗口往下挤，大小就丢了
//   顶边不看：WindowTabs 把窗口往下挤一个标签的高度是正常的
@MainActor
func settle(_ w: Live, _ r: CGRect) {
    adjustCount += 1
    let me = adjustCount
    for delay in [0.3, 0.7] {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                guard me == adjustCount, NSEvent.pressedMouseButtons == 0, let f = axFrame(w.element) else { return }
                if abs(f.minX - r.minX) > 2 || abs(f.width - r.width) > 2 || abs(f.maxY - r.maxY) > 2 { move(w, r) }
            }
        }
    }
}

// 窗口 w 在 WindowTabs 的一组里？是 → 整组摆到 r，返回 true；否 → 什么都不做，返回 false
@MainActor
func moveGroup(_ w: Live, _ r: CGRect) -> Bool {
    guard let members = WindowTabs.groups().first(where: { $0.contains(w.id) }) else { return false }
    Task { @MainActor in await WindowTabs.move(w, members, to: r) }
    return true
}

@MainActor
func adjust(_ w: Live, _ place: Place) {
    guard let r = spot(w, place), let f = axFrame(w.element) else { return }
    Glide.show([(f, r)])
    adjustCount += 1
    let me = adjustCount
    DispatchQueue.main.asyncAfter(deadline: .now() + Glide.lead) {
        MainActor.assumeIsolated {
            guard me == adjustCount else { return }     // 又点了别的摆法，这次不挪了
            if moveGroup(w, r) { return }
            if let r = adjustOnce(w, place) { settle(w, r) }
        }
    }
}

// 按 place 这种摆法，窗口 w 该在哪里、多大
func spot(_ w: Live, _ place: Place) -> CGRect? {
    guard let f = axFrame(w.element), let s = screen(of: f) else { return nil }
    let v = flip(s.visibleFrame)
    guard let u = place.unit else {
        return CGRect(x: v.midX - f.width / 2, y: max(v.minY, v.midY - f.height / 2), width: f.width, height: f.height).integral
    }
    // 左右两边各自取整，相邻两块正好贴在一起，不留缝也不重叠
    let x0 = (v.minX + v.width * u.minX).rounded(), x1 = (v.minX + v.width * u.maxX).rounded()
    let y0 = (v.minY + v.height * u.minY).rounded(), y1 = (v.minY + v.height * u.maxY).rounded()
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
}

// 摆一次，返回窗口应该在的位置和大小
func adjustOnce(_ w: Live, _ place: Place) -> CGRect? {
    guard let r = spot(w, place) else { return nil }
    move(w, r)
    // 窗口有最小尺寸，缩不到 r 那么小，或者大小固定？→ 贴着 r 靠屏幕边的那一侧放，不伸到屏幕外面
    guard let u = place.unit, let s = screen(of: r), let got = axFrame(w.element), abs(got.width - r.width) > 1 || abs(got.height - r.height) > 1 else { return r }
    let v = flip(s.visibleFrame)
    let x = u.maxX > 0.99 && u.minX > 0 ? r.maxX - got.width : u.minX > 0 ? r.midX - got.width / 2 : r.minX
    let y = u.minY > 0 ? r.maxY - got.height : r.minY
    let fit = CGRect(origin: CGPoint(x: max(v.minX, x), y: max(v.minY, y)), size: got.size)
    move(w, fit)
    return fit
}

// MARK: - 按住 fn 拖窗口，拖进虚线框

// 一个屏幕上的全部虚线框
@MainActor
final class ZoneView: NSView {
    private var boxes: [(rect: NSRect, base: CAShapeLayer, dash: CAShapeLayer)] = []
    // 松手就会放进去的那个框；以这个屏幕左下角为原点
    var hot: NSRect? { didSet { if hot != oldValue { for b in boxes { paint(b, b.rect == hot) } } } }

    init(frame: NSRect, zones: [NSRect]) {
        super.init(frame: frame)
        wantsLayer = true
        for z in zones.sorted(by: { $0.width * $0.height > $1.width * $1.height }) {
            let path = CGPath(roundedRect: CGRect(origin: .zero, size: z.size).insetBy(dx: 3, dy: 3), cornerWidth: 12, cornerHeight: 12, transform: nil)
            func shape() -> CAShapeLayer {
                let l = CAShapeLayer()
                l.frame = z
                l.path = path
                layer?.addSublayer(l)
                return l
            }
            // 先画一圈深色实线垫底，浅色窗口、深色窗口上都看得清虚线
            let base = shape()
            base.lineWidth = 4
            base.strokeColor = NSColor.black.withAlphaComponent(0.25).cgColor
            let dash = shape()
            dash.fillColor = nil
            dash.lineWidth = 2.5
            dash.lineDashPattern = [9, 6]
            paint((z, base, dash), false)
            boxes.append((z, base, dash))
            // 出现时从 0.97 倍轻轻弹到原大小
            if !Motion.reduced {
                for l in [base, dash] { l.add(Motion.spring("transform", from: Motion.scale(l, 0.97), to: CATransform3DIdentity), forKey: "in") }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func paint(_ b: (rect: NSRect, base: CAShapeLayer, dash: CAShapeLayer), _ on: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        b.base.fillColor = NSColor.controlAccentColor.withAlphaComponent(on ? 0.35 : 0.06).cgColor
        b.dash.strokeColor = (on ? NSColor.controlAccentColor : NSColor.white).cgColor
        CATransaction.commit()
        // 变蓝的框：虚线沿着边慢慢流动
        if on, !Motion.reduced {
            let flow = CABasicAnimation(keyPath: "lineDashPhase")
            flow.fromValue = 0
            flow.toValue = -15
            flow.duration = 0.6
            flow.repeatCount = .infinity
            b.dash.add(flow, forKey: "flow")
        } else { b.dash.removeAnimation(forKey: "flow") }
    }

    // 窗口放进 rect 这个框了：框亮一下再暗下去
    func landed(_ rect: NSRect) {
        guard let b = boxes.first(where: { $0.rect == rect }) else { return }
        let a = CAKeyframeAnimation(keyPath: "fillColor")
        a.values = [0.35, 0.55, 0.06].map { NSColor.controlAccentColor.withAlphaComponent($0).cgColor }
        a.keyTimes = [0, 0.25, 1]
        a.duration = 0.45
        b.base.add(a, forKey: "landed")
    }
}

// 按住 fn → 照当前布局里每个窗口的位置和大小画虚线框
// 按着 fn 拖一个窗口，鼠标在某个框里 → 这个框变色；这时松开鼠标 → 窗口变成这个框的位置和大小
//   几个框叠在一起时，选鼠标所在的最小的那个框
// 松开 fn → 虚线框消失；先松开 fn 再松开鼠标 → 窗口留在松手的地方，和平时拖窗口一样
// 先拖窗口再按 fn 也行
@MainActor
final class Zones {
    private let store: Store
    private var monitors: [Any] = []
    private var overlays: [NSPanel] = []
    private var zones: [CGRect] = []
    private var timer: Timer?
    private var grabbed: (id: CGWindowID, pid: pid_t, frame: CGRect)?   // 鼠标按下时按到的窗口，和它当时的位置
    private var dragged = false     // 这次按下鼠标后，用户拖动过窗口
    private var wasDown = false
    private var fnDown = false
    private var hinting = false     // 正显示着"还没有布局"那句提示

    init(_ s: Store) { store = s; listen() }

    // 没有辅助功能权限时收不到键盘消息 → 每 2 秒看一次，有权限了再开始听
    private func listen() {
        guard trusted() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in MainActor.assumeIsolated { self?.listen() } }
            return
        }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in MainActor.assumeIsolated { self?.handle(e) } }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { [weak self] e in MainActor.assumeIsolated { self?.handle(e) }; return e }) { monitors.append(m) }
    }

    private func handle(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown:
            let q = flip(CGRect(origin: NSEvent.mouseLocation, size: .zero)).origin
            dragged = false
            grabbed = onScreen().lazy.compactMap { w in WindowTabs.frame(w.id).map { (w.id, w.pid, $0) } }.first { $0.2.contains(q) }
        case .keyDown where e.keyCode == UInt16(kVK_Escape):
            hide()      // esc → 虚线框收起；正拖着窗口时，松手后窗口留在松手的地方
        case .keyDown:
            // fn 和别的键一起按（例如 fn+方向键）→ 不是要拖窗口，虚线框收起
            if fnDown, NSEvent.pressedMouseButtons & 1 == 0, e.keyCode != 179 { hide() }     // 179 是 fn 键自己
        default:
            guard e.keyCode == UInt16(kVK_Function) else { return }
            fnDown = e.modifierFlags.contains(.function)
            if !fnDown { hide(); return }
            // 按住 0.15 秒才出来：轻点一下 fn（例如切换输入法）时屏幕不闪
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in MainActor.assumeIsolated { if self?.fnDown == true { self?.show() } } }
        }
    }

    private func show() {
        guard timer == nil else { return }
        guard let l = store.current else {
            Hint.show("还没有布局。先按 ⌃⌥L，点“+”保存一个", seconds: nil)
            hinting = true
            return
        }
        zones = []
        for r in l.windows.map({ target(of: $0) }) where !zones.contains(where: { near($0, r) }) { zones.append(r) }
        for s in NSScreen.screens {
            let p = Glide.overlay(s)
            p.contentView = ZoneView(frame: NSRect(origin: .zero, size: s.frame.size), zones: zones.map { flip($0).offsetBy(dx: -s.frame.minX, dy: -s.frame.minY) })
            p.alphaValue = 0
            p.orderFrontRegardless()
            Motion.run(0.16) { p.animator().alphaValue = 1 }
            overlays.append(p)
        }
        wasDown = NSEvent.pressedMouseButtons & 1 != 0
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.track() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func hide() {
        fnDown = false
        if hinting { Hint.hide(); hinting = false }
        timer?.invalidate()
        timer = nil
        for p in overlays { Motion.run(0.14, { p.animator().alphaValue = 0 }, done: { p.orderOut(nil) }) }
        overlays = []
    }

    // 虚线框显示着的时候每秒看 60 次：用户在拖窗口吗、鼠标在哪个框里、松手了吗
    private func track() {
        let down = NSEvent.pressedMouseButtons & 1 != 0
        defer { wasDown = down }
        guard down || wasDown, let g = grabbed, let now = WindowTabs.frame(g.id) else { paint(nil); return }
        // 用户是在拖窗口吗？
        //   窗口没动 → 不是（例如在窗口里选文字）
        //   大小变了，并且左右有一边没动、上下也有一边没动，或者中心没动 → 不是，是在拖边角改大小
        //   其余 → 是。大小变了也算：贴在半边屏的窗口一拖出来，系统会把它恢复成原来的大小
        //   这次按下鼠标后只要算过一次"是"，到松手前一直算：绕一圈拖回原处附近松手，也放得进框
        func same(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 2 }
        let f = g.frame
        let still = same(now.minX, f.minX) && same(now.minY, f.minY) && same(now.width, f.width) && same(now.height, f.height)
        let resizing = !(same(now.width, f.width) && same(now.height, f.height))
            && ((same(now.minX, f.minX) || same(now.maxX, f.maxX)) && (same(now.minY, f.minY) || same(now.maxY, f.maxY))
                || same(now.midX, f.midX) && same(now.midY, f.midY))
        if down, !still, !resizing { dragged = true }
        let dragging = dragged
        let q = flip(CGRect(origin: NSEvent.mouseLocation, size: .zero)).origin
        let zone = dragging ? zones.filter { $0.contains(q) }.min { $0.width * $0.height < $1.width * $1.height } : nil
        paint(down ? zone : nil)
        guard !down else { return }
        grabbed = nil
        guard let zone else { return }
        for p in overlays { (p.contentView as? ZoneView)?.landed(flip(zone).offsetBy(dx: -p.frame.minX, dy: -p.frame.minY)) }
        Glide.show([(now, zone)])
        // 松手后等一小会儿，系统把窗口放下了、影子也走出去了，再摆窗口
        DispatchQueue.main.asyncAfter(deadline: .now() + Glide.lead) {
            MainActor.assumeIsolated {
                guard let w = liveWindows(g.pid).first(where: { $0.id == g.id }) else { return }
                if let old = saved(w, g.frame) { self.store.willMove([old]) }
                if moveGroup(w, zone) { return }
                move(w, zone)
                settle(w, zone)
            }
        }
    }

    private func paint(_ zone: CGRect?) {
        for p in overlays { (p.contentView as? ZoneView)?.hot = zone.map { flip($0).offsetBy(dx: -p.frame.minX, dy: -p.frame.minY) } }
    }
}

// MARK: - 面板里的零件

@MainActor var icons: [String: NSImage] = [:]
@MainActor var iconsAsked: Set<String> = []

// 程序 bundle 的图标。还没取过 → 先返回 nil，在后台向系统要，要到了再把 AlignMac 的窗口重画一遍
//   不能直接等：系统管图标的服务卡死时，等它会让整个 AlignMac 跟着卡住
@MainActor func icon(_ bundle: String) -> NSImage? {
    if let i = icons[bundle] { return i }
    guard iconsAsked.insert(bundle).inserted else { return nil }
    DispatchQueue.global(qos: .userInitiated).async {
        let i = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.icon(for: .applicationBundle)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                icons[bundle] = i
                func redraw(_ v: NSView) { v.needsDisplay = true; v.subviews.forEach(redraw) }
                NSApp.windows.compactMap { $0.contentView }.forEach(redraw)
            }
        }
    }
    return nil
}

// 画一个程序的图标
@MainActor
final class AppIcon: NSView {
    private let bundle: String
    init(_ b: String, frame: NSRect) { bundle = b; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) { icon(bundle)?.draw(in: bounds) }
}

// 能点的方块：鼠标移上去变亮，点一下执行 onClick
@MainActor
class Tile: NSView {
    var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            if !quiet { Motion.run(hovering ? 0.18 : 0.28) { animator().glow = hovering ? 1 : 0 } }
            hoverChanged()
        }
    }
    // 面板重新摆过以后，鼠标正好在这上面时由 Panel 调用 → 直接变亮，不播动画，免得先暗一下再亮
    func catchMouse() {
        quiet = true
        hovering = true
        quiet = false
        glow = 1
    }
    private(set) var quiet = false

    // 有多亮：0 是平时，1 是鼠标在上面；中间的值是正在变亮或变暗
    @objc dynamic var glow: CGFloat = 0 { didSet { needsDisplay = true } }
    override class func defaultAnimation(forKey key: NSAnimatablePropertyKey) -> Any? {
        key == "glow" ? CABasicAnimation() : super.defaultAnimation(forKey: key)
    }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }

    // 按下去缩小一点，松开弹回来
    func press(_ on: Bool) {
        guard !Motion.reduced, let l = layer else { return }
        let to = on ? Motion.scale(l, 0.95) : CATransform3DIdentity
        let from = l.presentation()?.transform ?? l.transform
        l.add(Motion.spring("transform", from: from, to: to, seconds: on ? 0.15 : 0.3), forKey: "press")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.transform = to
        CATransaction.commit()
    }
    var onClick: () -> Void = {}
    private var area: NSTrackingArea?
    func hoverChanged() {}
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // 只换掉自己加的那块：系统显示说明文字也靠这种区域，全删掉的话说明就出不来了
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { press(true) }
    override func mouseUp(with event: NSEvent) { press(false); if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() } }

    func describe(_ label: String) {
        toolTip = label
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }
    override func accessibilityPerformPress() -> Bool { onClick(); return true }
}

// 只有一个图标的小按钮
@MainActor
final class IconButton: Tile {
    private let symbol: String
    private let size: CGFloat
    init(_ symbol: String, _ label: String, size: CGFloat = 12, _ click: @escaping () -> Void) {
        self.symbol = symbol
        self.size = size
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        onClick = click
        describe(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        if glow > 0 {
            NSColor.labelColor.withAlphaComponent(0.1 * glow).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        }
        let c = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            .applying(.init(paletteColors: [Motion.mix(.labelColor, .controlAccentColor, glow)]))
        guard let i = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(c) else { return }
        i.draw(in: NSRect(x: bounds.midX - i.size.width / 2, y: bounds.midY - i.size.height / 2, width: i.size.width, height: i.size.height),
               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

// 一种摆法的按钮：画一个小屏幕，窗口要占的那一块涂上颜色
@MainActor
final class PlaceButton: Tile {
    private let place: Place
    init(_ p: Place, _ click: @escaping () -> Void) {
        place = p
        super.init(frame: NSRect(x: 0, y: 0, width: 43, height: 32))
        onClick = click
        describe(p.name)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        if glow > 0 {
            NSColor.labelColor.withAlphaComponent(0.1 * glow).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
        }
        let s = NSRect(x: bounds.midX - 13, y: bounds.midY - 9, width: 26, height: 18)
        let color = Motion.mix(NSColor.labelColor.withAlphaComponent(0.75), .controlAccentColor, glow)
        color.setStroke()
        let edge = NSBezierPath(roundedRect: s.insetBy(dx: 0.6, dy: 0.6), xRadius: 4, yRadius: 4)
        edge.lineWidth = 1.2
        edge.stroke()
        let inner = s.insetBy(dx: 3, dy: 3), u = place.unit ?? CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: inner.minX + inner.width * u.minX, y: inner.minY + inner.height * u.minY,
                                         width: inner.width * u.width, height: inner.height * u.height), xRadius: 1.5, yRadius: 1.5).fill()
    }
}

// 一个布局的卡片：上面是缩略图，下面是名字
//   点缩略图 → 恢复这个布局；点名字 → 改名；鼠标移上去 → 名字右边出现"更新"和"删除"两个按钮
//   两个按钮离缩略图 6 像素，点偏了也只会点到名字，不会恢复布局
//   isCurrent：按住 fn 时用的就是这个布局 → 缩略图左上角显示"fn"
@MainActor
final class CardView: Tile, NSTextFieldDelegate {
    static let size = NSSize(width: 114, height: 102)
    static let thumb = NSRect(x: 0, y: 0, width: 114, height: 74)
    var leaving = false                 // 这个布局删掉了，卡片正在消失，点它没反应
    let layout_: Layout?                // nil：第一张"+"卡片
    private let isCurrent: Bool
    private let tips: [NSString]        // 鼠标停在缩略图、名字、"fn"上时显示的说明
    let field = NSTextField(labelWithString: "")
    private var buttons: [IconButton] = []
    var onRename: (String) -> Void = { _ in }
    private var editing = false

    init(_ l: Layout?, isCurrent: Bool = false, update: @escaping () -> Void = {}, delete: @escaping () -> Void = {}) {
        layout_ = l
        self.isCurrent = isCurrent
        tips = l == nil ? ["把现在每个窗口的位置和大小存成一个布局"] : ["点一下，窗口都回到这个布局", "点一下改名", "按住 fn 把窗口拖进虚线框，虚线框就是这个布局"]
        super.init(frame: NSRect(origin: .zero, size: CardView.size))
        field.stringValue = l?.name ?? "保存当前布局"
        field.font = .systemFont(ofSize: 12)
        field.textColor = l == nil ? .secondaryLabelColor : .labelColor
        field.alignment = .center
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = false
        field.delegate = self
        field.focusRingType = .none
        field.frame = NSRect(x: 0, y: 82, width: 114, height: 18)
        addSubview(field)
        describe(l.map { "恢复 \($0.name)" } ?? "保存当前布局")
        toolTip = nil
        guard l != nil else { addToolTip(bounds, owner: tips[0], userData: nil); return }
        if isCurrent { addToolTip(CardView.badge, owner: tips[2], userData: nil) }
        addToolTip(isCurrent ? NSRect(x: 0, y: CardView.badge.maxY, width: 114, height: 74 - CardView.badge.maxY) : CardView.thumb, owner: tips[0], userData: nil)
        addToolTip(NSRect(x: 0, y: 80, width: 64, height: 22), owner: tips[1], userData: nil)
        buttons = [IconButton("arrow.triangle.2.circlepath", "用现在的窗口更新", size: 11, update), IconButton("trash", "删除", size: 11, delete)]
        for (i, b) in buttons.enumerated() {
            b.isHidden = true
            b.setFrameOrigin(NSPoint(x: 114 - 46 + CGFloat(i) * 24, y: 80))
            addSubview(b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    static let badge = NSRect(x: 5, y: 5, width: 20, height: 14)

    // 鼠标在卡片上、又没在改名 → 名字让出右边，显示两个按钮；否则 → 只显示名字
    override func hoverChanged() { layoutName() }
    private func layoutName() {
        let on = hovering && !editing && !buttons.isEmpty
        for b in buttons where on == b.isHidden || on != (b.alphaValue > 0) {
            if on { if b.isHidden { b.alphaValue = 0 }; b.isHidden = false }
            Motion.run(quiet ? 0 : 0.18, { b.animator().alphaValue = on ? 1 : 0 }, done: { [weak self, weak b] in
                guard let self else { return }
                if !(self.hovering && !self.editing) { b?.isHidden = true }
            })
        }
        let to = NSRect(x: 0, y: field.frame.minY, width: on ? 66 : 114, height: field.frame.height)
        if quiet || editing || Motion.reduced { field.frame = to } else { Motion.run(0.2) { field.animator().frame = to } }
    }

    // 名字没在编辑时，点在名字上算点在卡片上
    override func hitTest(_ point: NSPoint) -> NSView? {
        if leaving { return nil }
        let v = super.hitTest(point)
        return v === field && !editing ? self : v
    }
    override func mouseDown(with event: NSEvent) {
        if layout_ == nil || convert(event.locationInWindow, from: nil).y <= CardView.thumb.maxY { press(true) }
    }
    override func mouseUp(with event: NSEvent) {
        press(false)
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        if layout_ != nil, p.y > CardView.thumb.maxY { edit() } else { onClick() }
    }

    func edit() {
        editing = true
        layoutName()
        field.isEditable = true
        field.isSelectable = true
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }
    // 回车或点别的地方 → 用新名字；esc → 不改；清空 → 不改
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
        field.stringValue = layout_?.name ?? ""
        window?.makeFirstResponder(nil)
        return true
    }
    func controlTextDidEndEditing(_ obj: Notification) {
        guard editing else { return }
        editing = false
        layoutName()
        field.isEditable = false
        field.isSelectable = false
        field.drawsBackground = false
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { field.stringValue = layout_?.name ?? "" } else if name != layout_?.name { onRename(name) }
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = CardView.thumb
        let back = NSBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
        NSColor.labelColor.withAlphaComponent(0.06 + 0.06 * glow).setFill()
        back.fill()
        if glow > 0 {
            NSColor.controlAccentColor.withAlphaComponent(glow).setStroke()
            back.lineWidth = 1.5
            back.stroke()
        }
        guard let l = layout_ else {
            let c = NSImage.SymbolConfiguration(pointSize: 22, weight: .regular).applying(.init(paletteColors: [Motion.mix(.secondaryLabelColor, .controlAccentColor, glow)]))
            if let i = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?.withSymbolConfiguration(c) {
                i.draw(in: NSRect(x: box.midX - i.size.width / 2, y: box.midY - i.size.height / 2, width: i.size.width, height: i.size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            return
        }
        // 把记下的几个屏幕按真实的相对位置缩进卡片里，再从最后面的窗口画到最前面的窗口
        let screens = l.windows.map { $0.screen.frame }
        let all = screens.reduce(CGRect.null) { $0.union($1) }
        guard !all.isNull, all.width > 0, all.height > 0 else { return }
        let room = box.insetBy(dx: 8, dy: 8), k = min(room.width / all.width, room.height / all.height)
        func small(_ r: CGRect) -> NSRect {
            NSRect(x: room.midX + (r.minX - all.midX) * k, y: room.midY + (r.minY - all.midY) * k, width: r.width * k, height: r.height * k)
        }
        for s in Set(screens.map { NSStringFromRect($0) }).map({ NSRectFromString($0) }) {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: small(s), xRadius: 3, yRadius: 3).fill()
        }
        for w in l.windows.reversed() {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: small(w.screen.frame)).addClip()     // 伸到屏幕外面的部分不画
            let r = small(w.frame)
            let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5)
            NSColor.controlBackgroundColor.setFill()
            p.fill()
            NSColor.labelColor.withAlphaComponent(0.35).setStroke()
            p.lineWidth = 0.8
            p.stroke()
            let d = min(18, r.width * 0.7, r.height * 0.7)
            icon(w.bundle)?.draw(in: NSRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d), from: .zero, operation: .sourceOver,
                                fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            NSGraphicsContext.restoreGraphicsState()
        }
        guard isCurrent else { return }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: CardView.badge, xRadius: 4, yRadius: 4).fill()
        let text = NSAttributedString(string: "fn", attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .semibold), .foregroundColor: NSColor.white])
        let z = text.size()
        text.draw(at: NSPoint(x: CardView.badge.midX - z.width / 2, y: CardView.badge.midY - z.height / 2))
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

// MARK: - 面板

// 弹出面板时不把 AlignMac 叫到最前面，正在用的程序还在最前面，所以"当前窗口"就是用户刚才用的窗口
@MainActor
final class Panel: NSPanel {
    private let store: Store
    private let restorer = Restorer()
    private let content = FlippedView()
    private var glass: NSView!
    private var outside: Any?
    var lastApp: NSRunningApplication?      // 最后用的、不是 AlignMac 的程序
    private var trustTimer: Timer?
    private var focused: (window: Live, title: String)?  // 当前窗口；还没问到、或者最前面的程序没有窗口时是 nil
    private var asked = false                   // 问到了没有
    private var askCount = 0
    private weak var titleLabel: NSTextField?
    private var lineY: CGFloat = 0      // 分隔线现在的高度
    private var shown: [UUID: CardView] = [:]   // 面板里每个布局的卡片
    var iconRect: () -> NSRect? = { nil }   // 菜单栏图标的位置

    init(_ s: Store) {
        store = s
        super.init(contentRect: NSRect(x: 0, y: 0, width: 376, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        allowsToolTipsWhenApplicationIsInactive = true      // 面板弹出来时最前面的还是别的程序，不加这句说明文字出不来
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.cornerRadius = 20
            g.contentView = content
            glass = g
        } else {
            let v = NSVisualEffectView()
            v.material = .popover
            v.state = .active
            v.wantsLayer = true
            v.layer?.cornerRadius = 14
            v.layer?.masksToBounds = true
            v.addSubview(content)
            glass = v
        }
        content.wantsLayer = true
        contentView = glass
        setAccessibilityLabel("AlignMac")
    }
    override var canBecomeKey: Bool { true }

    private var rest = NSRect(x: 0, y: 0, width: 376, height: 200)  // 面板停稳时的位置和大小；动画播到一半时 frame 不等于它
    private var closing = false             // 正在淡出
    private var fadeCount = 0
    var isOpen: Bool { isVisible && !closing }

    // 弹出来：below 是菜单栏图标的位置（左下角为原点），面板挂在它下面；没给就以鼠标为中心
    //   面板马上出来，不等最前面的程序回答"当前窗口是哪个"（程序正卡着时要等一秒多）；回答到了再补上窗口的标题
    func open(below: NSRect?) {
        focused = nil
        asked = false
        let was = isOpen
        rebuild()
        askTarget()
        let mouse = NSEvent.mouseLocation
        let at = below.map { NSPoint(x: $0.midX, y: $0.minY) } ?? mouse
        let s = NSScreen.screens.first { NSMouseInRect(at, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let v = s.visibleFrame.insetBy(dx: 8, dy: 8)
        var top = below.map { $0.minY - 6 } ?? mouse.y + rest.height / 2
        top = max(min(top, v.maxY), v.minY + rest.height)
        rest.origin = NSPoint(x: max(v.minX, min(at.x - rest.width / 2, v.maxX - rest.width)), y: top - rest.height)
        // 从菜单栏图标弹出来 → 往下滑 10 像素到位；用快捷键弹出来 → 往上滑 10 像素到位；同时淡入
        fadeCount += 1
        closing = false
        ignoresMouseEvents = false
        if !was {
            alphaValue = 0
            setFrame(rest.offsetBy(dx: 0, dy: Motion.reduced ? 0 : below == nil ? -10 : 10), display: true)
        }
        makeKeyAndOrderFront(nil)
        Motion.run(0.22) {
            animator().alphaValue = 1
            animator().setFrame(rest, display: true)
        }
        // 点面板外面 → 收起
        if outside == nil {
            outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss("click outside") }
            }
        }
        waitForTrust()
    }

    // 还没有辅助功能权限 → 每秒看一次，用户一打开开关，面板就换成正常的；面板已经收起了（例如用户去了系统设置）就重新弹出来
    func waitForTrust() {
        guard !trusted(), trustTimer == nil else { return }
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard trusted(), let self else { return }
                self.trustTimer?.invalidate()
                self.trustTimer = nil
                if self.isOpen { self.rebuild(); self.askTarget() } else { self.open(below: self.iconRect()) }
            }
        }
    }

    // 在后台问最前面的程序：当前窗口是哪个
    private func askTarget() {
        guard trusted(), let app = current() else { asked = true; return }
        askCount += 1
        let me = askCount
        DispatchQueue.global(qos: .userInitiated).async {
            let w = focusedWindow(app)
            let title = w?.title ?? ""
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard me == self.askCount else { return }
                    self.asked = true
                    self.focused = w.map { ($0, title) }
                    if w == nil { if self.isOpen, !(self.firstResponder is NSText) { self.rebuild() } } else { self.titleLabel?.stringValue = title.isEmpty ? app.localizedName ?? "" : title }
                }
            }
        }
    }

    // why：为什么收起，写进日志，出问题时查得到
    func dismiss(_ why: String = "") {
        makeFirstResponder(nil)     // 正在改的名字先存下来
        if let o = outside { NSEvent.removeMonitor(o); outside = nil }
        guard isOpen else { return }
        closing = true
        log("panel closes: \(why)")
        ignoresMouseEvents = true       // 淡出时点得穿
        fadeCount += 1
        let me = fadeCount
        Motion.run(0.13, { animator().alphaValue = 0 }, done: { [weak self] in
            guard let self, me == self.fadeCount else { return }     // 淡出到一半又打开了
            self.closing = false
            self.orderOut(nil)
        })
    }

    override func cancelOperation(_ sender: Any?) { dismiss("esc") }     // esc

    // 菜单栏程序没有"编辑"菜单，改名时的 ⌘C ⌘V ⌘X ⌘A 要自己接；没在改名时 ⌘Z 撤销最后做的那一步
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command else { return super.performKeyEquivalent(with: event) }
        let text = firstResponder as? NSText
        switch event.charactersIgnoringModifiers?.lowercased() {     // 大写锁定打开时，系统给的是大写字母
        case "c" where text != nil: text?.copy(nil)
        case "v" where text != nil: text?.paste(nil)
        case "x" where text != nil: text?.cut(nil)
        case "a" where text != nil: text?.selectAll(nil)
        case "z" where text != nil: text?.undoManager?.undo()
        case "z": undo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    // 撤销最后做的那一步：
    //   改了布局 → 布局改回去
    //   只挪了一个窗口（点了一种摆法，或者按住 fn 拖的）→ 这个窗口挪回去，面板不收起，可以接着按 ⌘Z
    //   恢复了一个布局 → 面板收起，窗口全部挪回去
    private func undo() {
        guard let step = store.undo() else { NSSound.beep(); return }
        guard case .windows(let old, let minimized, let hidden) = step else { rebuild(); return }
        if old.count == 1, minimized.isEmpty, hidden.isEmpty, let o = old.first {
            guard let w = liveWindows(o.pid).first(where: { $0.id == o.windowID }) else {
                Hint.show("要挪回去的窗口已经关掉了", seconds: 4)
                return
            }
            let r = target(of: o)
            if let f = axFrame(w.element) { Glide.show([(f, r)]) }
            if moveGroup(w, r) { return }
            move(w, r)
            settle(w, r)
        } else {
            dismiss()
            glide(snapshot(), old)
            restorer.putBack(old, minimized: minimized, hidden: hidden)
        }
    }

    // 屏幕上的窗口 now 要挪到 to 记着的位置：同一个窗口（编号一样）画一块滑过去的影子
    private func glide(_ now: [SavedWindow], _ to: [SavedWindow]) {
        Glide.show(to.compactMap { t in now.first { $0.windowID == t.windowID && $0.pid == t.pid }.map { ($0.frame, target(of: t)) } })
    }

    // 恢复布局 l；先记下所有窗口现在的样子，⌘Z 能回来
    private func restore(_ l: Layout) {
        let apps = Set(l.windows.map { $0.bundle }).flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
        let minimized = apps.flatMap { liveWindows($0.processIdentifier) }.filter { axValue($0.element, kAXMinimizedAttribute) as? Bool == true }
        let before = snapshot()
        store.willMove(before, minimized: minimized, hidden: apps.filter { $0.isHidden })
        dismiss()
        store.setCurrent(l.id)
        glide(before, l.windows)
        DispatchQueue.main.asyncAfter(deadline: .now() + Glide.lead) { MainActor.assumeIsolated { self.restorer.start(l) } }
    }

    // 按现在的数据把面板里的东西重新摆一遍；左上角的位置不变。editID：摆完后让这个布局的名字直接进入改名状态
    private func rebuild(editID: UUID? = nil) {
        let old = isOpen ? shown : [:]      // 重新摆之前，每个布局的卡片
        shown = [:]
        content.subviews.forEach { $0.removeFromSuperview() }
        let pad: CGFloat = 14, width: CGFloat = 376
        var y = pad

        if !trusted() {
            let t = NSTextField(wrappingLabelWithString: "AlignMac 要有“辅助功能”权限才能读取和移动窗口。点下面的按钮，在列表里打开 AlignMac 的开关。")
            t.frame = NSRect(x: pad, y: y, width: width - pad * 2, height: 36)
            let b = NSButton(title: "打开系统设置", target: self, action: #selector(openSettings))
            b.bezelStyle = .rounded
            b.sizeToFit()
            b.setFrameOrigin(NSPoint(x: (width - b.frame.width) / 2, y: y + 46))
            content.addSubview(t)
            content.addSubview(b)
            y += 46 + b.frame.height + 8
            finish(width, y, gearY: nil)
            return
        }

        // 布局卡片：一行 3 张，第一张是"+"；超过 3 行时上下滚动
        var cards: [CardView] = store.layouts.map { l in
            let c = CardView(l, isCurrent: l.id == store.current?.id, update: { [weak self] in self?.update(l.id) }, delete: { [weak self] in
                self?.store.change { $0.removeAll { $0.id == l.id } }
                self?.rebuild()
            })
            c.onClick = { [weak self] in self?.restore(l) }
            c.onRename = { [weak self] name in
                self?.store.change { list in if let i = list.firstIndex(where: { $0.id == l.id }) { list[i].name = name } }
            }
            return c
        }
        let plus = CardView(nil)
        plus.onClick = { [weak self, weak plus] in
            if self?.save() == false { plus?.field.stringValue = "没有窗口可以保存" }
        }
        cards.insert(plus, at: 0)
        let grid = FlippedView()
        for (i, c) in cards.enumerated() {
            c.setFrameOrigin(NSPoint(x: CGFloat(i % 3) * (CardView.size.width + 3), y: CGFloat(i / 3) * (CardView.size.height + 8)))
            grid.addSubview(c)
            if let id = c.layout_?.id { shown[id] = c }
        }
        animateCards(old, in: grid)
        let rows = CGFloat((cards.count + 2) / 3), rowH = CardView.size.height + 8
        grid.frame = NSRect(x: 0, y: 0, width: 348, height: rows * rowH - 8)
        let scroll = NSScrollView(frame: NSRect(x: pad, y: y, width: 348, height: min(rows, 3.4) * rowH - 8))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false      // 滚动条会挡住卡片；第 4 行露出一截，看得出下面还有
        scroll.documentView = grid
        // 不用滚动时，卡片滑动的途中可以画到这块区域外面，不被切掉
        if rows <= 3 { scroll.clipsToBounds = false; scroll.contentView.clipsToBounds = false }
        content.addSubview(scroll)
        y = scroll.frame.maxY + 10

        let line = NSBox(frame: NSRect(x: pad, y: y, width: width - pad * 2, height: 1))
        line.boxType = .separator
        content.addSubview(line)
        y += 9

        // 当前窗口：图标和标题，下面两排摆法
        let app = current()
        let gearY = y
        if let app, focused != nil || !asked {
            content.addSubview(AppIcon(app.bundleIdentifier ?? "", frame: NSRect(x: pad, y: y + 1, width: 20, height: 20)))
            let t = NSTextField(labelWithString: focused.flatMap { $0.title.isEmpty ? nil : $0.title } ?? app.localizedName ?? "")
            titleLabel = t
            t.font = .systemFont(ofSize: 12)
            t.lineBreakMode = .byTruncatingTail
            t.frame = NSRect(x: pad + 25, y: y + 3, width: width - pad * 2 - 25 - 30, height: 17)
            content.addSubview(t)
            y += 28
            for row in Place.rows {
                for (i, p) in row.enumerated() {
                    let b = PlaceButton(p) { [weak self] in
                        guard let w = self?.focused?.window ?? focusedWindow(app) else { return }
                        if let f = axFrame(w.element), let old = saved(w, f) { self?.store.willMove([old]) }
                        adjust(w, p)
                    }
                    b.setFrameOrigin(NSPoint(x: pad + 2 + CGFloat(i) * 43, y: y))
                    content.addSubview(b)
                }
                y += 34
            }
        } else {
            y += 24
        }
        finish(width, y, gearY: gearY)
        if isOpen {
            // 按面板停稳以后的位置算鼠标在哪张卡片上：面板正在变高变矮，现在的位置不准
            let m = NSEvent.mouseLocation, p = NSPoint(x: m.x - rest.minX, y: rest.maxY - m.y)
            for c in cards where c.frame.offsetBy(dx: scroll.frame.minX, dy: scroll.frame.minY).contains(p) && scroll.frame.contains(p) { c.catchMouse() }
            slideLower(from: lineY, to: line.frame.minY)
        }
        lineY = line.frame.minY
        if let id = editID, let i = store.layouts.firstIndex(where: { $0.id == id }) {
            grid.scrollToVisible(cards[i + 1].frame)
            cards[i + 1].edit()
        }
    }

    // 卡片变了（保存、更新、删除、撤销）：old 是变之前每个布局的卡片
    //   新的布局 → 从 0.8 倍弹出来；删掉的 → 缩小、淡掉；换了地方的 → 滑过去；窗口更新过的 → 缩略图淡入
    private func animateCards(_ old: [UUID: CardView], in grid: NSView) {
        guard !old.isEmpty || isOpen else { return }
        for (id, c) in shown {
            guard let l = c.layer else { continue }
            guard let o = old[id] else {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.duration = 0.2
                l.add(fade, forKey: "opacity")
                if !Motion.reduced { l.add(Motion.spring("transform", from: Motion.scale(l, 0.8), to: CATransform3DIdentity), forKey: "in") }
                continue
            }
            let dx = o.frame.minX - c.frame.minX, dy = o.frame.minY - c.frame.minY
            if dx != 0 || dy != 0, !Motion.reduced {
                l.add(Motion.spring("transform", from: CATransform3DMakeTranslation(dx, dy, 0), to: CATransform3DIdentity), forKey: "slide")
            }
            if o.layout_?.windows.map({ $0.frame }) != c.layout_?.windows.map({ $0.frame }) {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.15
                fade.duration = 0.35
                l.add(fade, forKey: "opacity")
            }
        }
        for (id, o) in old where shown[id] == nil {
            o.leaving = true
            o.setAccessibilityElement(false)
            grid.addSubview(o, positioned: .below, relativeTo: nil)
            if !Motion.reduced, let l = o.layer { l.add(Motion.spring("transform", from: CATransform3DIdentity, to: Motion.scale(l, 0.8)), forKey: "out") }
            Motion.run(0.18, { o.animator().alphaValue = 0 }, done: { o.removeFromSuperview() })
        }
    }

    // 卡片多了或少了一行：分隔线和下面那些东西从原来的高度 from 滑到新的高度 to，和面板变高变矮同一个节奏
    private func slideLower(from: CGFloat, to: CGFloat) {
        guard from != to, !Motion.reduced else { return }
        for v in content.subviews where v.frame.minY >= to {
            let a = CABasicAnimation(keyPath: "transform")
            a.fromValue = CATransform3DMakeTranslation(0, from - to, 0)
            a.toValue = CATransform3DIdentity
            a.duration = 0.24
            a.timingFunction = Motion.ease
            v.wantsLayer = true
            v.layer?.add(a, forKey: "slide")
        }
    }

    private func finish(_ width: CGFloat, _ y: CGFloat, gearY: CGFloat?) {
        if let gearY {
            let g = IconButton("gearshape", "设置", size: 13) { [weak self] in self?.settings() }
            g.setFrameOrigin(NSPoint(x: width - 14 - 22, y: gearY))
            content.addSubview(g)
        }
        let size = NSSize(width: width, height: y + 10)
        // 顶边不动，往下变高；底边超出屏幕时整个往上挪
        var bottom = rest.maxY - size.height
        if isOpen, let v = screen?.visibleFrame { bottom = max(bottom, v.minY + 8) }
        let to = NSRect(x: rest.minX, y: bottom, width: size.width, height: size.height)
        let changed = to != rest
        rest = to
        content.setFrameSize(size)
        if isOpen, changed, !Motion.reduced {
            Motion.run(0.24, { animator().setFrame(to, display: true) }, done: { [weak self] in self?.invalidateShadow() })
        } else if !isOpen || changed {
            setFrame(to, display: true)
            invalidateShadow()
        }
    }

    private func current() -> NSRunningApplication? {
        let f = NSWorkspace.shared.frontmostApplication
        return f?.processIdentifier == getpid() ? lastApp : f
    }

    // 把现在的窗口存成一个新布局；屏幕上没有窗口 → 不存，返回 false
    private func save() -> Bool {
        let ws = snapshot()
        guard !ws.isEmpty else { return false }
        let l = Layout(name: store.freshName(), windows: ws)
        store.change { $0.append(l) }
        store.setCurrent(l.id)
        log("saved \(l.name): \(ws.count) windows")
        rebuild(editID: l.id)
        return true
    }

    private func update(_ id: UUID) {
        let ws = snapshot()
        guard !ws.isEmpty else { Hint.show("现在没有窗口可以保存", seconds: 4); return }
        store.change { list in if let i = list.firstIndex(where: { $0.id == id }) { list[i].windows = ws } }
        store.setCurrent(id)
        rebuild()
    }

    private func settings() {
        let m = NSMenu()
        let login = NSMenuItem(title: "开机自动启动", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        m.addItem(withTitle: "退出 AlignMac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { log("login item: \(error)") }
    }

    @objc private func openSettings() {
        // 请求一次权限，AlignMac 才会出现在"辅助功能"的列表里
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
    }
}

// MARK: - 启动

@MainActor var hotKeyAction: () -> Void = {}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = Store()
    private lazy var panel = Panel(store)
    private var status: NSStatusItem?
    private var zones: Zones?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: "AlignMac")
        item.button?.target = self
        item.button?.action = #selector(clickIcon)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.toolTip = "AlignMac（在任何地方按 ⌃⌥L 也能打开）"
        status = item
        panel.iconRect = { [weak self] in self?.iconRect() }
        panel.waitForTrust()

        panel.lastApp = NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == getpid() ? nil : $0 }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app, app.processIdentifier != getpid() else { return }
                let changed = self.panel.lastApp?.processIdentifier != app.processIdentifier
                self.panel.lastApp = app
                if changed { self.panel.dismiss("switched to \(app.localizedName ?? "?")") }     // 切到了别的程序 → 面板收起
            }
        }
        registerHotKey()
        zones = Zones(store)
        log("start trusted=\(trusted())")

        // 开机时自动启动的 → 安静地待在菜单栏；用户自己打开的 → 弹出面板
        let e = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = e?.eventID == kAEOpenApplication && e?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { self.panel.open(below: self.iconRect()) } } }
    }

    // 程序已经开着，又在"应用程序"里点了它 → 弹出面板
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.open(below: nil)
        return false
    }

    private func iconRect() -> NSRect? { status?.button?.window?.frame }

    @objc private func clickIcon() {
        if panel.isOpen { panel.dismiss() } else { panel.open(below: iconRect()) }
    }

    // ⌃⌥L：在鼠标的位置弹出面板，再按一次收起
    private func registerHotKey() {
        hotKeyAction = { [weak self] in
            guard let self else { return }
            if self.panel.isOpen { self.panel.dismiss() } else { self.panel.open(below: nil) }
        }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { hotKeyAction() } }
            return noErr
        }, 1, &spec, nil, nil)
        var ref: EventHotKeyRef?
        let r = RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(controlKey | optionKey), EventHotKeyID(signature: OSType(0x414C_474E), id: 1),
                                    GetApplicationEventTarget(), 0, &ref)
        if r != noErr { log("hot key not registered: \(r)") }
    }
}

@main
@MainActor
enum Main {
    static var delegate: AppDelegate?
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let d = AppDelegate()
        delegate = d
        app.delegate = d
        app.run()
    }
}
