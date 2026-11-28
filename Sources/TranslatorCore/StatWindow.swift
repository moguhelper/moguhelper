// 属性窗口（CHARACTER STAT）：按标签格子的颜色找（粉色 NAME…FAME、绿色 STR…LUK、详情里蓝色 ATTACK…JUMP，
// 2026-11-28 用户截图量的颜色），只识别这一块，读等级、职业、攻击范围、命中、回避、四维。
// 用来：升级推荐按自己打怪的快慢算、“打不打得中”直接说。数字只存在本机。
import CoreGraphics
import Foundation

public struct CharStats: Codable, Sendable, Equatable {
    public var level: Int?, job: String?
    /// 攻击（属性窗口写的伤害范围 “29 - 109”）
    public var attackMin: Int?, attackMax: Int?
    public var accuracy: Int?, evasion: Int?, weaponDef: Int?, magic: Int?
    public var str: Int?, dex: Int?, int: Int?, luk: Int?
    public var seen: Date = Date()
    public init() {}
    /// 平均一下打多少（范围中间）
    public var avgDamage: Double? { attackMin.flatMap { a in attackMax.map { Double(a + $0) / 2 } } }
    public var hasDetail: Bool { accuracy != nil || attackMax != nil }
}

public enum StatWindow {
    /// 标签格子的颜色（容差内）
    static func pink(_ c: (Int, Int, Int)) -> Bool { abs(c.0 - 204) < 22 && abs(c.1 - 79) < 22 && abs(c.2 - 130) < 22 }
    static func green(_ c: (Int, Int, Int)) -> Bool { abs(c.0 - 184) < 22 && abs(c.1 - 199) < 22 && abs(c.2 - 78) < 24 }
    static func blue(_ c: (Int, Int, Int)) -> Bool { abs(c.0 - 91) < 20 && abs(c.1 - 136) < 20 && abs(c.2 - 183) < 22 }

    /// 一种颜色的标签竖列：每行找长度在 lo…hi 像素的色段，左边对齐（±3）最多的那一组，至少 rows 行。返回列的外框（像素）
    static func column(_ p: MiniMap.Pix, _ test: ((Int, Int, Int)) -> Bool, lo: Int, hi: Int, rows: Int) -> CGRect? {
        var starts: [Int: [(x1: Int, y: Int)]] = [:]
        for y in stride(from: 0, to: p.h, by: 2) {
            var x = 0
            while x < p.w {
                guard test(p.rgb(x, y)) else { x += 1; continue }
                let x0 = x
                while x < p.w, test(p.rgb(x, y)) { x += 1 }
                if x - x0 >= lo, x - x0 <= hi { starts[x0 / 4, default: []].append((x, y)) }
            }
        }
        // 相邻的桶合在一起算（左边缘落在桶边上）
        guard let best = starts.keys.max(by: { (starts[$0]!.count + (starts[$0 + 1]?.count ?? 0)) < (starts[$1]!.count + (starts[$1 + 1]?.count ?? 0)) }) else { return nil }
        let runs = starts[best]! + (starts[best + 1] ?? [])
        guard runs.count >= rows else { return nil }
        let ys = runs.map(\.y), x1 = runs.map(\.x1).max()!
        return CGRect(x: best * 4, y: ys.min()!, width: x1 - best * 4, height: ys.max()! - ys.min()! + 2)
    }

    /// 在整个游戏窗口截图里找属性窗口：要识别的区域（左边基本信息 + 四维；打开了详情再加右边一块）。s：截图的缩放（1 = 点）
    public static func find(in im: CGImage, scale s: Int = 1) -> [CGRect]? {
        guard let p = MiniMap.Pix(im) else { return nil }
        // 标签格子约 46 点宽，里面有白字，把色段切开：数“从同一个左边缘开始、至少 6 像素”的色段（用户截图实测：粉色 18 行、蓝色 32 行，每 2 像素一行）
        guard let pk = column(p, pink, lo: 6 * s, hi: 60 * s, rows: 12 * s), pk.height > CGFloat(60 * s) else { return nil }
        var out: [CGRect] = []
        // 左半：粉色一列（NAME…FAME）往右约 170 点是数值；下面紧接四维（STR…LUK），整块约 225 点高。
        // 不按绿色找四维：背景的草地也是绿的
        // 左边多留 16 点：标签格子里的白字把色段切开，找到的左边缘可能偏右（截图实测偏了 12 点），别切掉 LEVEL 的 L
        out.append(CGRect(x: pk.minX - CGFloat(16 * s), y: pk.minY - CGFloat(4 * s), width: CGFloat(190 * s), height: CGFloat(225 * s)))
        // 详情（蓝色一列 ATTACK…JUMP）：在粉色列右边不远
        if let bl = column(p, blue, lo: 6 * s, hi: 75 * s, rows: 15 * s), bl.minX > pk.maxX, bl.minX - pk.minX < CGFloat(320 * s) {
            out.append(CGRect(x: bl.minX - CGFloat(6 * s), y: bl.minY - CGFloat(4 * s), width: CGFloat(176 * s), height: bl.height + CGFloat(8 * s)))
        }
        return out.map { $0.intersection(CGRect(x: 0, y: 0, width: p.w, height: p.h)) }.filter { !$0.isEmpty }
    }

    /// 识别出的行 → 属性。同一行的标签和数值可能被切成两段：按高度拼成一行再认
    public static func parse(_ lines: [OCRLine], into st: inout CharStats) {
        var rows: [(y: Double, t: String)] = []
        for l in lines.sorted(by: { ($0.minY, $0.minX) < ($1.minY, $1.minX) }) {
            let mid = (l.minY + l.maxY) / 2
            if let i = rows.firstIndex(where: { abs($0.y - mid) < (l.maxY - l.minY) * 0.6 }) { rows[i].t += " " + l.text } else { rows.append((mid, l.text)) }
        }
        func nums(_ s: String) -> [Int] {
            let t = s.replacingOccurrences(of: "(?<=[0-9])[Oo]|[Oo](?=[0-9])", with: "0", options: .regularExpression)   // 只改夹在数字旁的 O（别把 EVASION 的 O 当 0）
            let re = try! NSRegularExpression(pattern: "[0-9]+")
            return re.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { Range($0.range, in: t).flatMap { Int(t[$0]) } }
        }
        for r in rows {
            let t = r.t.trimmingCharacters(in: .whitespaces), up = t.uppercased(), n = nums(t)
            func label(_ k: String) -> Bool { up.hasPrefix(k) || up.contains(k + " ") }
            if label("LEVEL"), let v = n.first, v > 0, v < 251 { st.level = v }
            else if label("JOB") { st.job = t.split(separator: " ").dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces) }
            else if label("ATTACK"), n.count >= 2, n[0] <= n[1] { st.attackMin = n[0]; st.attackMax = n[1] }
            else if label("ACCURACY") || label("ACCURAC"), let v = n.first { st.accuracy = v }
            else if label("EVASION") || label("AVOID"), let v = n.first { st.evasion = v }
            else if label("WEAPON DEF"), let v = n.first { st.weaponDef = v }
            else if up.hasPrefix("MAGIC") && !up.contains("DEF"), let v = n.first { st.magic = v }
            else if label("STR"), let v = n.first { st.str = v }
            else if label("DEX"), let v = n.first { st.dex = v }
            else if label("INT"), let v = n.first { st.int = v }
            else if label("LUK"), let v = n.first { st.luk = v }
        }
        st.seen = Date()
    }
}
