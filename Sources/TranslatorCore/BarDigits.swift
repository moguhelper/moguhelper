// 状态栏的数字（HP[605/605]、MP[974/974]、EXP 28.119[51.22%]）：游戏自带的 5×7 小像素字，按字形一个像素一个像素地对，
// 不经过系统文字识别。系统识别坏掉时（2026-11-28 整个系统的识别服务卡死过）经验统计照样能读；以后做 Windows 版也原样能用。
// 字模是 2026-11-28 从 800×600 窗口的样例截图里采的（每个都和系统识别读出的数字对过）。
import CoreGraphics
import Foundation

public enum BarDigits {
    public struct Token: Sendable, Equatable {
        public var text: String
        /// 游戏像素：左边、上边
        public var x: Int, y: Int
    }
    static let font: [(c: Character, g: [String])] = [
        ("0", [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."]),
        ("1", [".#", "##", ".#", ".#", ".#", ".#", ".#"]),
        ("2", [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"]),
        ("3", [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."]),
        ("4", ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."]),
        ("5", ["#####", "#....", "#....", ".###.", "....#", "#...#", ".###."]),
        ("6", [".###.", "#...#", "#....", "####.", "#...#", "#...#", ".###."]),
        ("7", ["#####", "....#", "....#", "....#", "...#.", "..#..", "..#.."]),
        ("8", [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."]),
        ("9", [".###.", "#...#", "#...#", ".####", "....#", "#...#", ".###."]),
        ("[", ["##", "#.", "#.", "#.", "#.", "#.", "##"]),
        ("]", ["##", ".#", ".#", ".#", ".#", ".#", "##"]),
        ("/", ["...", "..#", "..#", ".#.", ".#.", "#..", "#.."]),
        ("%", [".#....#", "#.#..#.", ".#..#..", "...#...", "..#..#.", ".#..#.#", "#....#."]),
        (",", ["..", "..", "..", "..", "..", ".#", "#."]),
        (".", ["#"]),     // 只有最下面一个点：只在数字中间认
    ]

    /// im：状态栏那条截图（50 点高）；s：一点几个像素。返回读到的几段（从左到右），一段里没有空隙
    public static func read(_ im: CGImage, scale s: Int) -> [Token] {
        guard s >= 1, let p = MiniMap.Pix(im) else { return [] }
        var best: [Token] = []
        // 截图可能错开一个像素，哪个读到的字多用哪个
        for o in 0..<s {
            let t = scan(p, s, o, o)
            if t.map(\.text.count).reduce(0, +) > best.map(\.text.count).reduce(0, +) { best = t }
        }
        return best
    }

    static func scan(_ p: MiniMap.Pix, _ s: Int, _ ox: Int, _ oy: Int) -> [Token] {
        let w = (p.w - ox) / s, h = (p.h - oy) / s
        guard w > 20, h > 9 else { return [] }
        var m = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w { let c = p.rgb(ox + x * s, oy + y * s); m[y * w + x] = c.0 + c.1 + c.2 > 330 } }
        func on(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && m[y * w + x] }
        // 这个字形在 (x, y) 一点不差，且左右各一列、上下各一行是空的（不是更大的字、图案的一部分）
        func fits(_ g: [String], _ x: Int, _ y: Int) -> Bool {
            let gw = g[0].count, rows = g.count == 1 ? Array(repeating: ".", count: 6) + g : g
            guard x + gw <= w, y + 7 <= h else { return false }
            for (j, r) in rows.enumerated() { for (i, ch) in r.enumerated() where on(x + i, y + j) != (ch == "#") { return false } }
            for j in 0..<7 where on(x - 1, y + j) || on(x + gw, y + j) { return false }
            for i in 0..<gw where on(x + i, y - 1) || on(x + i, y + 7) { return false }
            return true
        }
        var out: [Token] = []
        for y in 0..<(h - 6) {
            var x = 0
            while x < w {
                // 一段从数字或括号开始
                guard let first = font.first(where: { !".,%/]".contains($0.c) && fits($0.g, x, y) }) else { x += 1; continue }
                var t = String(first.c), px = x + first.g[0].count, gap = 0
                while px < w, gap <= 4 {     // 1 的左边一列是空的，和前一个字之间最多空 4 列
                    if let g = font.first(where: { fits($0.g, px, y) }), g.c != "." || t.last?.isNumber == true {
                        t.append(g.c); px += g.g[0].count; gap = 0
                    } else { px += 1; gap += 1 }
                }
                // 末尾的点不算（数字后面的杂点）
                while t.last == "." || t.last == "," { t.removeLast() }
                if t.count >= 2 { out.append(Token(text: t, x: x, y: y)) }
                x = px
            }
        }
        return out.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
    }

    /// 经验那段（带 %）→ 交给 ExpReading.candidates 的文字
    public static func expText(_ tokens: [Token]) -> String? {
        guard let t = tokens.last(where: { $0.text.contains("%") && $0.text.contains("[") }),
              t.text.range(of: "^[0-9][0-9.,]*\\[[0-9]{1,3}[.,][0-9]{2}%\\]?$", options: .regularExpression) != nil else { return nil }
        return "EXP " + t.text
    }
    /// HP、MP：[现在/上限]，从左到右
    public static func gauges(_ tokens: [Token]) -> [(now: Int, max: Int)] {
        tokens.compactMap { t in
            guard let r = t.text.range(of: "^\\[([0-9]+)/([0-9]+)\\]$", options: .regularExpression) else { return nil }
            let n = t.text[r].dropFirst().dropLast().split(separator: "/").compactMap { Int($0) }
            return n.count == 2 && n[0] <= n[1] ? (n[0], n[1]) : nil
        }
    }
}
