// NPC 问答：只看屏幕，不替用户选。
// 冒险岛的 NPC 问答是“答错马上说”：每题答错都有自己的一句（Anne：CREEP / not right / stranger / Liar / Wrong），
// 答对才问下一题（MeowDB 任务页核对过，2026-11-29；之前以为全答完才说错，改成按整串猜，是错的）。所以：
// - 选完被说错 → 刚选的这题错，标 ✗；
// - 选完接着问下一题 → 刚选的这题对，标 ✓（只在出过错的问答里显示，平时的菜单、出租车不标）；
// - 得了经验 → 刚选的对；
// - 又问回这一串里问过的题（答错后从头来）→ 最后选的那题错。
import Foundation

public struct QuizMemory: Codable, Sendable {
    public enum Mark: Sendable, Equatable { case right, wrong, tryThis }
    struct Entry: Codable, Sendable {
        var question: String
        var options: [String]
        /// 得过经验确认的
        var right: Int?
        /// 推出来是错的
        var wrong: [Int] = []
        /// 在没过的一串里出现过（才算问答题；平时的菜单、出租车不标）
        var quiz = false
        /// 任务卡推出来的（main 每次看到这页时给）
        var backed: Int?
    }
    struct Pick: Codable, Sendable, Equatable { var q: Int; var a: String }
    var entries: [Entry] = []
    /// 没过的每一串（按顺序选了什么）
    var failed: [[Pick]] = []
    private enum CodingKeys: String, CodingKey { case entries, failed }
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        entries = try c.decodeIfPresent([Entry].self, forKey: .entries) ?? []
        failed = try c.decodeIfPresent([[Pick]].self, forKey: .failed) ?? []
    }

    // 这次运行里的状态
    private var run: [Pick] = []
    private var cur: Int?, curMap: [Int] = [], sel: Int?
    private var curBody = "", curCount = 0
    private var lastAt = Date.distantPast
    private var closedAt: Date?
    /// 关了对话框、没被说错的一串：之后得了经验就算对；又问回其中的题就算没过
    private var ended: (run: [Pick], t: Date)?

    static func isWrong(_ s: String) -> Bool {
        s.range(of: "\\b(you'?re wrong|wrong|incorrect|stranger|not right|try again|not the (right|correct) answer|that'?s not it|that'?s not|think (again|carefully|harder)|once more|not quite|oops|hmm+|nope|liar|lying|creep|who are you|get lost|go away|i don'?t have a (dad|mom|father|mother))\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func norm(_ s: String) -> String { String(Fuzzy.normalize(s)) }
    static func same(_ a: String, _ b: String) -> Bool { Fuzzy.similar(a, b, tolerance: 0.2) }

    /// 现在这页第 k 个选项 → 记录里的第几个（顺序可能打乱、字可能认错）
    static func map(_ old: [String], _ new: [String]) -> [Int]? {
        var out = [Int](repeating: -1, count: new.count), used = Set<Int>()
        // 先配一字不差的，再配像的（Bettie / Batty / Betty 互相都“像”）
        for (k, o) in new.enumerated() { if let i = old.indices.first(where: { !used.contains($0) && norm(old[$0]) == norm(o) }) { used.insert(i); out[k] = i } }
        for (k, o) in new.enumerated() where out[k] < 0 {
            let cand = old.indices.filter { !used.contains($0) && same(old[$0], o) }
            guard let i = cand.min(by: { Fuzzy.distance(Array(norm(old[$0])), Array(norm(o)), limit: 6) < Fuzzy.distance(Array(norm(old[$1])), Array(norm(o)), limit: 6) }) else { continue }
            used.insert(i); out[k] = i
        }
        // 认花的那个：数量一样、别的都没挪位置，就按位置
        if out.contains(-1) {
            guard old.count == new.count, out.indices.allSatisfy({ out[$0] == -1 || out[$0] == $0 }) else { return nil }
            return Array(new.indices)
        }
        return out
    }
    private func find(_ q: String, _ opts: [String]) -> Int? {
        entries.firstIndex { Fuzzy.similar($0.question, q, tolerance: 0.15) && Self.map($0.options, opts) != nil }
    }
    /// 先找一字不差的（“Betty” 和 “Bettie” 也算像，别对错了），没有才找最像的
    private func index(_ q: Int, _ a: String) -> Int? {
        let o = entries[q].options.map(Self.norm)
        if let i = o.firstIndex(of: a) { return i }
        let d = o.map { Fuzzy.distance(Array($0), Array(a), limit: 4) }
        guard let best = d.indices.min(by: { d[$0] < d[$1] }), Self.same(o[best], a), d.filter({ $0 == d[best] }).count == 1 else { return nil }
        return best
    }

    /// 看到一页对话。backed：任务卡推出的第几个（这页的顺序）。有新的记录返回 true（要存盘）
    public mutating func page(_ body: String, options: [String], quiz: Bool = false, backed: Int? = nil, now: Date = Date()) -> Bool {
        if let c = closedAt {
            closedAt = nil
            if now.timeIntervalSince(c) > 4 { endRun(now) }
            curBody = ""
        }
        guard body.filter(\.isLetter).count >= 6 else { return false }
        // 还是同一页（重新识别了一次）
        if !curBody.isEmpty, Fuzzy.similar(curBody, body, tolerance: 0.15), curCount == options.count { return false }
        var learned = false
        settle()
        curBody = body; curCount = options.count; lastAt = now
        if options.count < 2 {
            if Self.isWrong(body), !run.isEmpty { fail(run); run = []; learned = true }
            return learned
        }
        // 任务列表（(Lv.22) …）、没有问号的菜单不算题
        guard options.count <= 8, body.contains("?"), !options.contains(where: { $0.lowercased().hasPrefix("(lv") }) else { return learned }
        let i: Int
        if let f = find(body, options) { i = f } else { entries.append(Entry(question: body, options: options)); i = entries.count - 1 }
        let m = Self.map(entries[i].options, options) ?? Array(options.indices)
        // 又问回这一串里问过的题：这一串没过（答错后从头再来）
        if run.contains(where: { $0.q == i }) { fail(run); run = []; learned = true }
        // 关了对话框以后又问回上一串的题（答错直接关掉、过一会儿重来）
        if run.isEmpty, let e = ended, now.timeIntervalSince(e.t) < 600, e.run.contains(where: { $0.q == i }), quiz || entries[i].quiz {
            fail(e.run); ended = nil; learned = true
        }
        // 接着问到另一题：刚选的那个对了
        if let l = run.last, l.q != i { passed(l) }
        if let b = backed, b < m.count, m[b] >= 0, entries[i].backed != m[b] { entries[i].backed = m[b] }
        if quiz, !entries[i].quiz { entries[i].quiz = true; learned = true }
        cur = i; curMap = m
        return learned
    }
    /// 现在箭头停在第几个（这页的顺序，按下去之前一直更新）
    public mutating func select(_ i: Int) { if cur != nil { sel = i } }
    /// 选了、对话框直接关掉（没看到下一页）
    public mutating func answer(now: Date = Date()) { settle() }
    /// 对话框关了
    public mutating func close(now: Date = Date()) { if closedAt == nil { closedAt = now } }
    /// 得了经验：刚才这一串（或刚关掉的那串）都对
    public mutating func reward(now: Date = Date()) -> Bool {
        settle()
        let r: [Pick]
        if !run.isEmpty, now.timeIntervalSince(lastAt) < 60 { r = run; run = [] }
        else if let e = ended, now.timeIntervalSince(e.t) < 60 { r = e.run; ended = nil }
        else { return false }
        for p in r {
            guard let k = index(p.q, p.a) else { continue }
            entries[p.q].right = k
            entries[p.q].wrong.removeAll { $0 == k }
        }
        return true
    }

    /// 上一页选的那个记进这一串
    private mutating func settle() {
        if let c = cur, let s = sel, s < curMap.count, curMap[s] >= 0, curMap[s] < entries[c].options.count {
            run.append(Pick(q: c, a: Self.norm(entries[c].options[curMap[s]])))
        }
        cur = nil; sel = nil; curMap = []
    }
    private mutating func endRun(_ now: Date) {
        settle()
        if !run.isEmpty { ended = (run, now) }
        run = []
    }
    /// 这一串在最后一题被说错：最后那题错，前面的都过了
    private mutating func fail(_ r: [Pick]) {
        guard let last = r.last else { return }
        if !failed.contains(r) { failed.append(r) }
        if failed.count > 300 { failed.removeFirst(failed.count - 300) }
        for p in r { entries[p.q].quiz = true }
        for p in r.dropLast() { passed(p) }
        guard let k = index(last.q, last.a) else { return }
        if !entries[last.q].wrong.contains(k) { entries[last.q].wrong.append(k) }
        if entries[last.q].right == k { entries[last.q].right = nil }
        if entries[last.q].backed == k { entries[last.q].backed = nil }
    }
    /// 选了这个之后接着问下一题：这个对
    private mutating func passed(_ p: Pick) {
        guard let k = index(p.q, p.a) else { return }
        entries[p.q].right = k
        entries[p.q].wrong.removeAll { $0 == k }
    }
    /// 这一页每个选项的标记（这页的顺序）
    public func marks(_ body: String, options: [String]) -> [Int: Mark] {
        guard let i = find(body, options), let m = Self.map(entries[i].options, options) else { return [:] }
        let e = entries[i]
        var out: [Int: Mark] = [:]
        for (k, o) in m.enumerated() where o >= 0 {
            if e.right == o, e.quiz { out[k] = .right } else if e.wrong.contains(o) { out[k] = .wrong }
        }
        // 只剩一个没错的：就是它
        let left = m.indices.filter { m[$0] >= 0 && out[$0] != .wrong }
        if e.quiz, !out.values.contains(.right), left.count == 1, out.values.contains(.wrong) { out[left[0]] = .tryThis }
        return out
    }
}
