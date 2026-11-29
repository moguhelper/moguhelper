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
    public static func id(_ en: String) -> Int? {
        if let i = byKey[key(en)]?.id { return i }
        return ItemDB.same(en, in: all).flatMap { byKey[key($0)]?.id }
    }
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
