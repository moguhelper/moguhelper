// 公开版的物品名：
// 中文名：Glossary.json 的 "items"，我们自己翻的（不是游戏原文）；
// 英文名单：知识包 ItemNames.json（攻略站目录里的名字和大类，CC BY 4.0），只用来纠正认错、认残的名字。
import Foundation

public enum ItemNames {
    static func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    /// 自己翻的中文名：英文 key → 中文
    static let zhTable: [String: String] = {
        // 打包后的 app 里 Bundle.module 找不到会直接崩溃：先找 app 自己的资源（和 Glossary 加载一样）
        guard let u = Bundle.main.url(forResource: "Glossary", withExtension: "json") ?? Bundle.module.url(forResource: "Glossary", withExtension: "json"), let d = try? Data(contentsOf: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let m = j["items"] as? [String: String] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in m { out[key(k)] = v }
        return out
    }()
    /// 英文名单（知识包）
    public static let all: [String] = table.map(\.en)
    /// lv 需求等级；req 需求属性（STR/DEX/INT/LUK/POP）；cls 能用的职业；inc 加的属性；slots 能砸几张卷；spd 攻速；wt 武器种类；scroll 卷轴成功率和加什么；q 任务物品
    struct Scroll: Decodable { var rate: Int; var inc: [String: Int]? }
    private struct I: Decodable {
        var en: String; var k: String?; var p: Int?
        /// OSMS 物品编号（运行时按需下载图标用）
        var id: Int?
        var lv: Int?; var req: [String: Int]?; var cls: [String]?; var inc: [String: Int]?
        var slots: Int?; var spd: Int?; var wt: String?; var scroll: Scroll?; var q: Bool?; var untradable: Bool?
    }
    private static let table: [I] = {
        struct F: Decodable { var items: [I] }
        let u = ProcessInfo.processInfo.environment["CT_ITEMNAMES"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.url(forResource: "ItemNames", withExtension: "json")
        guard let u, let d = try? Data(contentsOf: u), let f = try? JSONDecoder().decode(F.self, from: d) else { return [] }
        return f.items
    }()
    private static let prices: [String: Int] = { var m: [String: Int] = [:]; for i in table { if let p = i.p { m[key(i.en)] = m[key(i.en)] ?? p } }; return m }()
    private static let kinds: [String: String] = { var m: [String: String] = [:]; for i in table { if let k = i.k { m[key(i.en)] = m[key(i.en)] ?? k } }; return m }()
    /// 大类：potion、use、etc、quest、armor、weapon、scroll、setup、cash、ammo、accessory
    public static func kind(_ en: String) -> String? { kinds[key(en)] }
    /// 卖给 NPC 商店一个多少钱（知识包，OSMS 客户端数据；和玩家在商店读到的核对过）。自己在商店读到的价钱优先，这个只补没读到的
    public static func sell(_ en: String) -> Int? { prices[key(en)] }
    private static let byKey: [String: I] = { var m: [String: I] = [:]; for i in table { m[key(i.en)] = m[key(i.en)] ?? i }; return m }()
    /// OSMS 物品编号：名字一样的直接给；捡东西提示里被截断（“Beige Plain Ro..”）、认错一个字母的，名单里只有一个对得上才给
    public static func id(_ en: String) -> Int? { dropName(en).flatMap { byKey[key($0)]?.id } }
    /// 捡东西提示里的名字 → 名单里的全名：一样的；被截断的（“Green Mushroo...”“Horny Mushroo:..” 末尾带杂字）、认错一个字母的，
    /// 名单里只有一个对得上才给。掉落按全名记，同一样东西不会因为截断分成两格
    /// category：捡东西提示末尾的种类（“(Etc)”“(Use)”…，HuntLog.category）。名字被截断、几样东西开头一样时按种类挑
    /// （“Orange Mushro... (Etc)” 只有 Orange Mushroom Cap 是其他类，2026-11-29）；点券道具（cash）打怪不会掉，不算
    public static func fullName(_ en: String, category: String?) -> String? {
        guard let c = category else { return fullName(en) }
        let kinds: Set<String> = ["Etc": ["etc", "quest"], "Use": ["use", "potion", "scroll", "ammo"], "Equip": ["armor", "weapon", "accessory"], "Setup": ["setup"]][c] ?? []
        guard !kinds.isEmpty else { return fullName(en) }
        let pool = table.filter { kinds.contains($0.k ?? "") }
        if let i = pool.first(where: { key($0.en) == key(en) }) { return i.en }
        var t = en.trimmingCharacters(in: .whitespaces)
        while let l = t.last, ".…:,".contains(l) { t.removeLast() }
        let k = key(t)
        if k.count >= 6 {
            let hit = Set(pool.filter { key($0.en).hasPrefix(k) }.map(\.en))
            if hit.count == 1 { return hit.first }
        }
        if let f = fullName(en), pool.contains(where: { $0.en == f }) { return f }
        return nearest(k, in: pool)
    }
    /// 掉落记录里存的截断名字（当时没记种类）：几种掉落种类各试一次，只有一种挑得出、或都挑出同一个才用
    public static func dropName(_ en: String) -> String? {
        if let f = fullName(en) { return f }
        let hits = Set(["Etc", "Use", "Equip", "Setup"].compactMap { fullName(en, category: $0) })
        return hits.count == 1 ? hits.first : nil
    }
    public static func fullName(_ en: String) -> String? {
        if let i = byKey[key(en)] { return i.en }
        if let n = ItemDB.same(en, in: all) { return n }
        // 开源识别常把 t、i 认成 l（“Slale”“Potlon”）：换回来正好是一样东西的名字
        let alike = Set(lookalikes(en).compactMap { byKey[key($0)]?.en })
        if alike.count == 1 { return alike.first }
        // 末尾的点、冒号这类杂字去掉，按开头找（“Horny Mushro”）
        let k = key(en)
        if k.count >= 8 {
            let hit = Set(table.filter { key($0.en).hasPrefix(k) }.map(\.en))
            if hit.count == 1 { return hit.first }
        }
        return nearest(k)
    }
    /// 认错一两个字母（“Mil Jug” → Milk Jug）：在全部物品名里找最像的，只有一个最像、而且明显比第二像的近才用。
    /// 4–7 个字母差 1 个，8 个以上差 2 个
    static func nearest(_ k: String) -> String? { nearest(k, in: table) }
    private static func nearest(_ k: String, in pool: [I]) -> String? {
        guard k.count >= 4 else { return nil }
        let limit = k.count >= 8 ? 2 : 1
        let a = Array(k)
        var best: [(String, Int)] = []
        for i in pool {
            let b = Array(key(i.en))
            guard abs(b.count - a.count) <= limit else { continue }
            let d = Fuzzy.distance(a, b, limit: limit + 1)
            if d <= limit { best.append((i.en, d)) }
        }
        guard let m = best.map(\.1).min() else { return nil }
        let top = Set(best.filter { $0.1 == m }.map(\.0))
        return top.count == 1 ? top.first : nil
    }
    /// 把每个 l 分别换成 i、t（最多 4 个 l）
    static func lookalikes(_ s: String) -> [String] {
        var out = [""]
        var ls = 0
        for c in s {
            if c == "l", ls < 4 { ls += 1; out = out.flatMap { [$0 + "l", $0 + "i", $0 + "t"] } } else { out = out.map { $0 + String(c) } }
        }
        return out.filter { $0 != s }
    }
    /// 被切掉开头的名字（“…e Potion x1 earned” 读成 “Potlon”）：不是哪样东西的全名，却是好几样东西名字的最后几个词。
    /// 认不出是哪一样，别记成一样新东西
    public static func isCutTail(_ en: String) -> Bool {
        guard fullName(en) == nil else { return false }
        let tails = Set(([en] + lookalikes(en)).map { " " + key($0) })
        let hits = table.filter { i in let k = " " + i.en.lowercased().split(separator: " ").map { key(String($0)) }.joined(separator: " "); return tails.contains { t in k.hasSuffix(t.replacingOccurrences(of: "  ", with: " ")) } }
        return hits.count >= 2
    }
    /// 全部有编号的物品（名字、编号），一次下完图标用
    public static var allIDs: [(name: String, id: Int)] { table.compactMap { i in i.id.map { (i.en, $0) } } }
    /// 图标地址（OSMS 公开图片，图片版权归 Nexon，只下到玩家本机，不进包、不上传）
    public static func iconURL(_ en: String) -> URL? {
        id(en).map { URL(string: String(format: "https://osmsdataexplorer.com/data/current/images/items/%08d.png", $0))! }
    }
    /// 能用的职业（英文，OSMS 写法 Warrior/Magician/Bowman/Thief/Pirate）；nil = 不限或不知道
    public static func classes(_ en: String) -> [String]? { byKey[key(en)]?.cls }
    /// 需求等级
    public static func level(_ en: String) -> Int? { byKey[key(en)]?.lv }
    /// 一句话的资料（只有事实，自己的话）：“15 级 · 战士 · 力量 30 敏捷 10 · 攻击力 +32 · 能砸 7 张卷 · 单手剑”
    public static func facts(_ en: String) -> String? {
        guard let i = byKey[key(en)] else { return nil }
        var t: [String] = []
        if let l = i.lv { t.append("\(l) 级") }
        if let c = i.cls, !c.isEmpty { t.append(c.map { PackWords.job($0) }.joined(separator: "、")) }
        if let r = i.req, !r.isEmpty { t.append(PackWords.stats(r, plus: false)) }
        if let n = i.inc, !n.isEmpty { t.append(PackWords.stats(n, plus: true)) }
        if let w = i.wt { t.append(PackWords.weapon(w)) }
        if let s = i.spd { t.append("攻速 \(s)") }
        if let s = i.slots { t.append("能砸 \(s) 张卷") }
        if let s = i.scroll { t.append("成功率 \(s.rate)%" + (s.inc.map { $0.isEmpty ? "" : "，" + PackWords.stats($0, plus: true) } ?? "")) }
        if i.q == true { t.append("任务物品") }
        if i.untradable == true { t.append("不能交易") }
        return t.isEmpty ? nil : t.joined(separator: " · ")
    }
    /// 后面接一句“你能用 / 你用不了”（知道自己职业、物品限职业时）
    public static func usable(_ en: String, job: String? = JobName.current) -> String {
        guard let c = classes(en), !c.isEmpty, let j = job.flatMap(JobName.base) else { return "" }
        return c.contains(j) ? "（你能用）" : "（你的职业用不了）"
    }
    private static let snapper = NameSnap(table.map(\.en), rule: .items)

    /// 中文名（我们自己翻的）；没有返回 nil，交给系统翻译
    public static func zh(_ en: String) -> String? { zhTable[key(en)] }
    /// 认错一两个字母的 → 名单里的写法（规则见 NameSnap.Rule.items）
    public static func fix(_ s: String) -> String? { snapper.fix(s) }
    /// 任务目标名：认错的字母按名单改回（Blue Mushroom Caa），图标边缘粘在前面的杂字去掉（SaPig's Ribbon）。对不上原样返回
    public static func clean(_ s: String) -> String {
        if let f = fix(s) { return f }
        let a = Array(s)
        for n in 1...3 where a.count > n + 4 && a[n].isUppercase {
            if let f = snapper.exact(String(a[n...])) { return f }
        }
        // 最后一个词被挡住认花了（Blue Mushroom aza）：前面的词都对、最后一个词一样长，名单里只有一个
        let w = s.split(separator: " ").map(String.init)
        if w.count >= 3, w.dropLast().joined().count >= 8 {
            let head = w.dropLast().map { $0.lowercased() }, n = w.last!.count
            let hits = all.filter { c in let v = c.split(separator: " ").map(String.init); return v.count == w.count && v.dropLast().map { $0.lowercased() } == head && v.last!.count == n }
            if Set(hits).count == 1 { return hits[0] }
        }
        return s
    }
}
