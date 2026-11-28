// 认错一两个字母的名字 → 名单里的正确写法。物品、怪、任务目标、NPC 共用这一份规则（和游戏无关，换游戏也能用）。
// 比较时不分大小写、不管空格标点；名字越长容错越多；两个一样像的不猜。
import Foundation

public struct NameSnap: Sendable {
    public struct Rule: Sendable {
        /// 名字多长容几个字母：(至少几个字母, 容错几个)，长的写在前面；比最短的还短就不改
        public var steps: [Step]
        /// 数字要一模一样（Potion 2 和 Potion 3 是两样东西）
        public var sameDigits = false
        public struct Step: Sendable { public var atLeast: Int, allow: Int }
        public init(_ steps: [(Int, Int)], sameDigits: Bool = false) {
            self.steps = steps.map { Step(atLeast: $0.0, allow: $0.1) }; self.sameDigits = sameDigits
        }
        func limit(_ n: Int) -> Int { steps.first { n >= $0.atLeast }?.allow ?? 0 }

        /// 物品名：12 个字母以上容 2 个，6 个以上容 1 个，数字要一样
        public static let items = Rule([(12, 2), (6, 1)], sameDigits: true)
        /// 怪名：10 个以上容 2 个，5 个以上容 1 个
        public static let mobs = Rule([(10, 2), (5, 1)])
        /// 任务目标（怪名、东西名混在一起）：8 个以上容 2 个，4 个以上容 1 个（Leat → Leaf）
        public static let targets = Rule([(8, 2), (4, 1)])
        /// 只容 1 个字母（NPC 对话里整段像怪名的）
        public static let one = Rule([(5, 1)])
    }

    public let rule: Rule
    private let byKey: [String: String]
    private let keyed: [(name: String, key: [Character])]

    public init<S: Sequence>(_ names: S, rule: Rule) where S.Element == String {
        self.rule = rule
        var m: [String: String] = [:], k: [(String, [Character])] = []
        for n in names { let c = Self.key(n); if m[String(c)] == nil { m[String(c)] = n; k.append((n, c)) } }
        byKey = m; keyed = k
    }

    /// 比较用的键：小写、只留字母数字
    public static func key(_ s: String) -> [Character] { Array(s.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// 名单里有没有（大小写、空格标点不管）
    public func exact(_ s: String) -> String? { byKey[String(Self.key(s))] }

    /// 名单里的写法；一模一样的直接给，差几个字母的只在最像的只有一个时给，对不上返回 nil
    public func fix(_ s: String) -> String? {
        let k = Self.key(s)
        if let n = byKey[String(k)] { return n }
        let lim = rule.limit(k.count)
        guard lim > 0 else { return nil }
        let digits = rule.sameDigits ? k.filter(\.isNumber) : []
        var best: [String] = [], bd = Int.max
        for (n, nk) in keyed where abs(nk.count - k.count) <= lim && (!rule.sameDigits || nk.filter(\.isNumber) == digits) {
            let d = Fuzzy.distance(k, nk, limit: lim)
            guard d <= lim else { continue }
            if d < bd { bd = d; best = [n] } else if d == bd { best.append(n) }
        }
        return best.count == 1 ? best[0] : nil
    }
}
