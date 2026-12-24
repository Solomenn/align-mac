// 测试用：模拟鼠标
// 用法：Mouse type 文字 / down x y / move x y / up x y / click x y / hover x y / dclick x y / rclick x y / mclick x y / scroll x y 行数 / key 键码 0 0 / ctrl 键码 0 0（按住 ⌃ 再按这个键）/ chord 键码 0 0（按住 ⌃⌥ 再按这个键）/ cmd 键码 0 0（按住 ⌘ 再按这个键）/ cmdshift 键码 0 0（按住 ⌘⇧ 再按这个键）
// （x、y 以主屏幕左上角为原点；scroll 的行数为负是往下滚）
import CoreGraphics
import Foundation

@main
enum Main {
    static func main() {
        let a = CommandLine.arguments
        // type 文字：把这段文字打进正在输入的地方
        if a[1] == "type" {
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                e?.flags = []
                let u = Array(a[2].utf16)
                e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
                e?.post(tap: .cghidEventTap)
                usleep(50_000)
            }
            return
        }
        let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
        // 鼠标事件一律不带修饰键：前面模拟过 ⌘W 之类的组合键后，系统可能还以为 ⌘ 按着，
        //   这时点程序坞图标就成了 ⌘+点（在访达里显示这个程序），不是普通的点
        func post(_ type: CGEventType) {
            let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
            e?.flags = []
            e?.post(tap: .cghidEventTap)
        }
        // 组合键按完以后，再发一个"修饰键都松开了"的事件
        func releaseModifiers() {
            for key: CGKeyCode in [55, 56, 59, 58] {   // ⌘ ⇧ ⌃ ⌥
                let e = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)
                e?.type = .flagsChanged
                e?.flags = []
                e?.post(tap: .cghidEventTap)
            }
        }
        switch a[1] {
        case "fndown", "fnup":      // 按住、松开 fn 键
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: a[1] == "fndown")
            e?.type = .flagsChanged
            e?.flags = a[1] == "fndown" ? .maskSecondaryFn : []
            e?.post(tap: .cghidEventTap)
        case "down":
            post(.mouseMoved); usleep(150_000); post(.leftMouseDown)
        case "move":
            post(.leftMouseDragged)
        case "up":
            post(.leftMouseUp)
        case "click":
            post(.mouseMoved); usleep(150_000); post(.leftMouseDown); usleep(80_000); post(.leftMouseUp)
        case "cmdclick":    // 按住 ⌘ 点一下
            post(.mouseMoved); usleep(150_000)
            for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
                e?.flags = .maskCommand
                e?.post(tap: .cghidEventTap)
                usleep(80_000)
            }
            releaseModifiers()
        case "dclick":
            post(.mouseMoved); usleep(150_000)
            for n in 1...2 {
                for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                    let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
                    e?.flags = []
                    e?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                    e?.post(tap: .cghidEventTap)
                    usleep(40_000)
                }
            }
        case "hover":
            post(.mouseMoved)
        case "glide", "glidefn":       // 像手一样平滑地拖：glide x1 y1 x2 y2 … 从第一个点按下，每段 0.7 秒先慢后快再慢，每秒 120 步，最后一个点停 0.3 秒再松开
            let v = a.dropFirst(2).compactMap { Double($0) }
            var c = CGPoint(x: v[0], y: v[1])
            post(.mouseMoved); usleep(300_000); post(.leftMouseDown); usleep(80_000)
            for j in stride(from: 2, to: v.count - 1, by: 2) {
                let from = c
                for i in 1...84 {
                    let t = Double(i) / 84, k = t * t * (3 - 2 * t)
                    c = CGPoint(x: from.x + (v[j] - from.x) * k, y: from.y + (v[j + 1] - from.y) * k)
                    CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: c, mouseButton: .left)?.post(tap: .cghidEventTap)
                    usleep(8_333)
                }
            }
            usleep(300_000)
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: c, mouseButton: .left)?.post(tap: .cghidEventTap)
            if a[1] == "glidefn" {      // 松开鼠标 3 毫秒后松开 fn：两只手一起松开
                usleep(3_000)
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: false)
                e?.type = .flagsChanged; e?.flags = []; e?.post(tap: .cghidEventTap)
            }
        case "flick":       // 很快地点一下：按下 30 毫秒就松开，松开后鼠标马上挪到 200 像素外
            post(.mouseMoved); usleep(300_000); post(.leftMouseDown); usleep(30_000); post(.leftMouseUp)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: p.x - 200, y: p.y + 200), mouseButton: .left)?
                .post(tap: .cghidEventTap)
        case "fastdrag":    // 很快地拖一下：从 x y 按下，120 毫秒内拖到 a[4] a[5] 松开，松开后鼠标马上挪走
            let q = CGPoint(x: Double(a[4])!, y: Double(a[5])!)
            post(.mouseMoved); usleep(300_000); post(.leftMouseDown)
            for i in 1...6 {
                let m = CGPoint(x: p.x + (q.x - p.x) * Double(i) / 6, y: p.y + (q.y - p.y) * Double(i) / 6)
                usleep(18_000)
                CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: m, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: q, mouseButton: .left)?.post(tap: .cghidEventTap)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: q.x, y: q.y + 250), mouseButton: .left)?
                .post(tap: .cghidEventTap)
        case "rclick":
            func postR(_ type: CGEventType) {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .right)?.post(tap: .cghidEventTap)
            }
            post(.mouseMoved); usleep(150_000); postR(.rightMouseDown); usleep(80_000); postR(.rightMouseUp)
        case "mclick":
            func postM(_ type: CGEventType) {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .center)?.post(tap: .cghidEventTap)
            }
            post(.mouseMoved); usleep(150_000); postM(.otherMouseDown); usleep(80_000); postM(.otherMouseUp)
        case "scroll":
            post(.mouseMoved); usleep(150_000)
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(a[4])!, wheel2: 0, wheel3: 0)
            e?.location = p
            e?.post(tap: .cghidEventTap)
        case "key":
            let code = CGKeyCode(a[2])!
            CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
            usleep(50_000)
            CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
        case "cmd", "cmdshift", "cmdcaps":     // 按住 ⌘（cmdshift：⌘⇧）再按键码 a[2] 那个键
            let code = CGKeyCode(a[2])!
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                e?.flags = a[1] == "cmd" ? .maskCommand : a[1] == "cmdcaps" ? [.maskCommand, .maskAlphaShift] : [.maskCommand, .maskShift]
                e?.post(tap: .cghidEventTap)
                usleep(50_000)
            }
            releaseModifiers()
        case "ctrl":    // 按住 ⌃ 再按键码 a[2] 那个键（⌃→ ⌃← 是切换桌面）
            let code = CGKeyCode(a[2])!
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                e?.flags = [.maskControl]
                if (123...126).contains(code) { e?.flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
                e?.post(tap: .cghidEventTap)
                usleep(50_000)
            }
            releaseModifiers()
        case "chord":   // 按住 ⌃⌥ 再按键码 a[2] 那个键
            let code = CGKeyCode(a[2])!
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                e?.flags = [.maskControl, .maskAlternate]
                // 方向键（键码 123 到 126）：真键盘按下时还带着 fn 和数字键盘两个标记，照样带上
                if (123...126).contains(code) { e?.flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
                e?.post(tap: .cghidEventTap)
                usleep(50_000)
            }
            releaseModifiers()
        default:
            break
        }
        usleep(60_000)
    }
}
