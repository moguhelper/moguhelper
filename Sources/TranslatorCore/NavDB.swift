// 任务导航的公共部分：要导航的任务（NavTarget）、名字的中文、任务进度怎么认、下一步打谁。
// 不带地图表、任务表：任务的事实来自任务卡（QuestCards，OSMS 开源数据），地图来自知识包（MoguPack）和自己走过的。
import Foundation

/// 现在要导航的任务
public struct NavTarget: Codable, Sendable, Equatable {
    public var title: String
    /// 还没接（正文是接任务前的那段）
    public var notStarted = false
    /// 要打的怪（英文名）；guess = 从说明文字、物品名猜的
    public var mobs: [String] = []
    public var mobGuess = false
    /// 已经接了（看到进度、追踪里有、或正文是接了以后的那段）
    public var accepted: Bool? = nil
    /// 屏幕上目标的中文、系统翻译的一句说明
    public var zh: [String: String]? = nil
    public var brief: String? = nil
    /// 刚和谁说完话接的
    public var giver: String? = nil
    /// 屏幕上的英文（找人名、地名用，只存本机）
    public var en: String? = nil
    /// 要的东西（屏幕上的英文名，排好序）。同名的几个任务（“Nella & Kerning City Citizens” 里 Don Hwang、Shumi 的委托）靠它分开
    public var part: String? = nil
    /// 没有要收集的东西（只要找人说话的一步）：用正文开头区分是系列里的哪一步（“说:idelivered…”）
    public static func talkPart(_ paragraphs: [String]) -> String? {
        let s = String(paragraphs.joined(separator: " ").lowercased().filter(\.isLetter).prefix(40))
        return s.count >= 20 ? "说:" + s : nil
    }
    /// 两个“说:”是不是同一步（识别有一两个字母出入）
    public static func samePart(_ a: String, _ b: String) -> Bool {
        guard a.hasPrefix("说:"), b.hasPrefix("说:") else { return a == b }
        return Fuzzy.distance(Array(a), Array(b), limit: 6) <= 6
    }
    /// 几级才能交（屏幕上写的“Reaching Level 10”）
    public var level: Int? = nil
    /// 屏幕上的英文标题（任务的身份按它对任务卡；title 是翻译出来的中文，每次可能不一样）
    public var enTitle: String? = nil
    public init(title: String, notStarted: Bool = false) { self.title = title; self.notStarted = notStarted }
}

public final class NavDB: @unchecked Sendable {
    /// 我们定好的中文名（QuestNames.json，任务窗口翻译也用它）
    private let zhMob: [String: String], zhItem: [String: String]

    public static let shared: NavDB = {
        let names = (Bundle.main.url(forResource: "QuestNames", withExtension: "json") ?? Bundle.module.url(forResource: "QuestNames", withExtension: "json"))
            .flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return NavDB(mob: names?["mob"] as? [String: String] ?? [:], item: names?["item"] as? [String: String] ?? [:])
    }()
    private init(mob: [String: String], item: [String: String]) { zhMob = mob; zhItem = item }

    /// 怪物名（头顶显示英文，中英都写）
    public func mobName(_ en: String) -> String { zhMob[en].map { "\($0) \(en)" } ?? en }
    /// 任务物品名：先用任务名字表（和任务窗口译文一致），再查自己翻的物品名
    public func itemName(_ en: String) -> String { zhItem[en] ?? ItemNames.zh(en) ?? en }
    /// 是不是怪（怪物资料 Monsters.json）
    public func hasMob(_ en: String) -> Bool { MobIndex.isMob(en) }
    /// 整段就是一个怪物名，只认错一个字母（Stume → Stump）：改回来。本来就是名字、是普通单词、像好几个名字的不动
    public func fixName(_ s: String) -> String {
        guard MobIndex.strict.exact(s) == nil, let n = MobIndex.strict.fix(s) else { return s }
        let words = s.split(separator: " ").map { $0.lowercased() }
        return words.count == 1 && SpellCheck.isCorrect(words[0]) ? s : n
    }


    // MARK: 进度（任务详情里的 “75 / 75”）

    /// 这一屏看到的目标 → 进度。按任务卡核对名字（QuestCore）：认花的对回去，卡上没有的不收
    public func progress(_ objectives: [(name: String, count: String)], target t: NavTarget) -> [String: [Int]] {
        let needs = QuestCore.needs(text: t.en ?? "")
        var out: [String: [Int]] = [:]
        for o in objectives {
            let n = o.count.split(separator: "/").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard n.count == 2, n[1] > 0 else { continue }
            if QuestHelper.plausible(o.name), let c = QuestCore.canonical(o.name, needs: needs) { out[c] = Self.refit(n, wants: QuestCards.counts(c)) }
        }
        return out
    }


    /// 要几个和任务卡对不上：斜杠认错了位置（“77/20” 读成 “7/720”）。把数字连起来重新切，切出来要几个正好是卡上数的那一种才用；
    /// 先试不丢字的切法，没有再试把中间一个 7/1 当成斜杠的。几种都行、都不行就原样
    public static func refit(_ n: [Int], wants: [Int]) -> [Int] {
        guard n.count == 2, !wants.isEmpty, !wants.contains(n[1]) else { return n }
        let d = Array(String(n[0]) + String(n[1]))
        func fits(_ a: [Character], _ b: [Character]) -> [Int]? {
            guard !a.isEmpty, !b.isEmpty, b.first != "0" || b.count == 1, let x = Int(String(a)), let y = Int(String(b)), wants.contains(y), x <= 9999 else { return nil }
            return [x, y]
        }
        let plain = (1..<d.count).compactMap { fits(Array(d[..<$0]), Array(d[$0...])) }
        if plain.count == 1 { return plain[0] }
        guard plain.isEmpty else { return n }
        let cut = (1..<max(1, d.count - 1)).filter { "71".contains(d[$0]) }.compactMap { fits(Array(d[..<$0]), Array(d[($0 + 1)...])) }
        return cut.count == 1 ? cut[0] : n
    }

    /// 这个目标要打哪种怪（打怪目标就是它；交物品的按物品名开头猜：Blue Mushroom Cap → Blue Mushroom）
    public func mob(forObjective name: String, target t: NavTarget) -> String? {
        if let m = t.mobs.first(where: { Fuzzy.similar($0, name, tolerance: 0.15) }) { return m }
        if MobIndex.isMob(name) { return name }
        return MobIndex.names.filter { name.hasPrefix($0 + " ") || name.hasPrefix($0 + "'s ") }.max { $0.count < $1.count }
    }

    public enum Next: Sendable, Equatable { case mob(String), end, keep }
    /// 按进度决定接下来去哪：全够了 → 去交；有没打够的怪 → 去打它；剩下的不知道打谁 → 不动
    public func next(_ p: [String: [Int]], target t: NavTarget) -> Next {
        guard !p.isEmpty else { return .keep }
        for n in p.keys.sorted() where p[n]![0] < p[n]![1] { if let m = mob(forObjective: n, target: t) { return .mob(m) } }
        return p.values.allSatisfy { $0[0] >= $0[1] } ? .end : .keep
    }

    // MARK: 名字比较

    /// 只留字母数字；像 I 的（! | l 1）都当 i，免得 “Tunnel II” 认成 “Tunnel !!” 对不上
    static func norm(_ s: String) -> [Character] {
        s.lowercased().compactMap { c in
            if "!|l1".contains(c) { return "i" }
            return c.isLetter || c.isNumber ? c : nil
        }
    }
    /// 末尾的编号（II、III、<Area 2>…）。差一个字就是另一张图，必须一模一样，不能容错
    static func roman(_ s: String) -> String {
        guard let w = s.split(whereSeparator: { " <>()".contains($0) }).last else { return "" }
        let t = String(norm(String(w)))
        return t.allSatisfy({ "ivx".contains($0) }) || t.allSatisfy(\.isNumber) ? t : ""
    }

    /// “Squishy Liquid 49 730”：斜杠认成了 7、1、l 这类竖的字。
    /// 任务卡上写了要几个（Squishy Liquid 要 30 个）就按它拆；没写的：拆出来“有几个 ≤ 要几个”、都不以 0 开头的只有一种才算（O730 → 0 / 30）。
    /// 已经有斜杠、两种拆法都说得通的，原样返回
    public func fixCount(_ s: String) -> String {
        guard !s.contains("/"), let r = s.range(of: "\\s[0-9Oo]+\\s*[71lI|][0-9 ]+$", options: .regularExpression) else { return s }
        let name = s[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        let tail = s[r].replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "[Oo]", with: "0", options: .regularExpression)
        guard name.filter(\.isLetter).count >= 3 else { return s }
        let d = Array(tail)
        var hits = Set<String>()
        for i in 1..<max(1, d.count - 1) where "71lI|".contains(d[i]) {
            let have = String(d[..<i]), need = String(d[(i + 1)...])
            guard let a = Int(have), let b = Int(need), String(a) == have, String(b) == need, b > 0, a <= b, b <= 999 else { continue }
            hits.insert("\(a) / \(b)")
        }
        // 几种拆法：任务卡上这样东西要几个，对上的那种
        if hits.count > 1 {
            let wants = Set(QuestCards.counts(name))
            let fit = hits.filter { h in Int(h.split(separator: "/").last!.trimmingCharacters(in: .whitespaces)).map(wants.contains) ?? false }
            if fit.count == 1 { hits = fit }
        }
        return hits.count == 1 ? "\(name) \(hits.first!)" : s
    }
}
