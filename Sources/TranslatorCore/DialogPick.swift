// NPC 对话里的选项（不是测验题）：按任务卡上的事实推该选哪个。
// 2026-11-29 Anne（Research on Animal Fossils）连问几题、全答完才说错：
// 谁让你来 → mom（卡上写“她的孩子”）；要什么 → Stuffed Drake Skull（卡上的物品）；在哪见到妈妈 → Ellinia（接任务的地方）。
// 推不出来、两个一样像就不标；剩下的交给 QuizMemory 按整串试。
import Foundation

/// 系统识别会把英文吐成长得一样的俄文 / 希腊字母（“Anne” → “Аппе”，2026-11-29 实机每次都这样）。
/// 整个单词都能换成英文字母才换（真的俄文聊天不动）
public enum Latin {
    static let map: [Character: Character] = [
        "А": "A", "В": "B", "Е": "E", "К": "K", "М": "M", "Н": "H", "О": "O", "Р": "P", "С": "C", "Т": "T", "Х": "X", "У": "Y",
        "І": "I", "Ј": "J", "Ѕ": "S", "Ү": "Y",
        "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x", "і": "i", "ј": "j", "ѕ": "s", "п": "n", "һ": "h", "ԁ": "d", "ԛ": "q", "ԝ": "w", "ӏ": "l",
        "Α": "A", "Β": "B", "Ε": "E", "Ζ": "Z", "Η": "H", "Ι": "I", "Κ": "K", "Μ": "M", "Ν": "N", "Ο": "O", "Ρ": "P", "Τ": "T", "Υ": "Y", "Χ": "X",
        "ο": "o", "ν": "v", "ι": "i", "κ": "k", "ρ": "p", "τ": "t", "υ": "u",
    ]
    public static func fix(_ s: String) -> String {
        guard s.contains(where: { map[$0] != nil }) else { return s }
        var out = "", word = ""
        func flush() {
            let foreign = word.filter { !$0.isASCII }
            out += !foreign.isEmpty && foreign.allSatisfy({ map[$0] != nil }) ? String(word.map { map[$0] ?? $0 }) : word
            word = ""
        }
        for ch in s { if ch.isLetter { word.append(ch) } else { flush(); out.append(ch) } }
        flush()
        return out
    }
}

extension NpcTags {
    /// 对话框左边头像下的名牌：识别出的几行 → NPC 名字。
    /// 不要按钮字（END CHAT 也在那一块里，2026-11-29 被当成名字，任务助手显示“去找 END CHAT”）；俄文字母换回英文；按任务卡上的 NPC 名纠正
    public static func portrait(_ lines: [String]) -> String? {
        let ls = lines.map { Latin.fix($0).trimmingCharacters(in: .whitespaces) }
            .filter { $0.range(of: "^(end ?chat|next|prev|ok|yes|no|accept|decline|quit|close)$", options: [.regularExpression, .caseInsensitive]) == nil && !$0.uppercased().contains("CHAT") }
        let names = ls.compactMap(name)
        guard !names.isEmpty else { return nil }
        for n in names { if let k = QuestCards.talkNames.first(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) { return k } }
        // 认错一个字母（名字长的两个）：只有一个像的才改
        for n in names {
            let a = Fuzzy.normalize(n), lim = a.count >= 6 ? 2 : 1
            guard a.count >= 3 else { continue }
            let near = QuestCards.talkNames.filter { Fuzzy.distance(a, Fuzzy.normalize($0), limit: lim) <= lim }
            if near.count == 1 { return near[0] }
        }
        return names.max { $0.count < $1.count }
    }
}

public enum DialogPick {
    /// 和这个 NPC 说话时该看哪几张卡：对话框菜单上列的任务（“(Lv.17) Research on Animal Fossils (Complete)”）、
    /// 正在做的任务里提到他的、这个 NPC 发 / 收的任务。不再只靠“现在在做哪个任务”（重启、换追踪任务就没了）
    public static func titles(npc: String?, menu: [String], active: [String]) -> [String] {
        var out = menu
        if let n = npc?.lowercased(), n.count >= 3 {
            for c in QuestCards.cards {
                let who = (c.talk?.who ?? []) + [c.start?.npc, c.end?.npc].compactMap { $0 }
                let mine = [c.start?.npc, c.end?.npc].compactMap { $0?.lowercased() }.contains(n)
                if mine || active.contains(c.title) && who.contains(where: { $0.lowercased() == n }) { out.append(c.title) }
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }
    /// 卡（按英文标题）→ 对话事实拼成的几句（不是原文）：“Betty Anne her daughter Stuffed Drake Skull Ellinia”
    public static func cardTexts(_ titles: [String], npc: String? = nil) -> [String] {
        titles.flatMap { t in QuestCards.cards.filter { $0.title == t } }.compactMap { c in
            guard let k = c.talk else { return nil }
            // 接任务的 NPC 在哪（“Where did you meet my mom?” → Betty 在 Ellinia）。
            // 说话的这个 NPC 自己在哪不算：Anne 在 The Hill East of Henesys，带上它 Henesys 和 Ellinia 打平，推不出（2026-11-29）
            let me = npc?.lowercased()
            let place = c.start.flatMap { $0.npc?.lowercased() == me ? nil : $0.place }
            return ([c.title] + (k.who ?? []) + [c.start?.npc, c.end?.npc].compactMap { $0 } + [place].compactMap { $0 } + (k.kid.map { ["\($0) daughter"] } ?? []) + (k.items ?? [])).joined(separator: " . ")
        }
    }
    /// 返回第几个（从 0 起）和一句理由
    public static func answer(options: [String], npc: String? = nil, texts: [String]) -> (index: Int, why: String)? {
        guard options.count >= 2 else { return nil }
        let all = texts.map { $0.lowercased() }.filter { !$0.isEmpty }
        // 只看提到这个 NPC 的；一个都没有就不推（2026-11-29 退回去看所有任务，别的任务里有 dad，推错了被 Anne 骂）
        guard let n = npc?.lowercased(), n.count >= 3 else { return nil }
        let ts = all.filter { $0.contains(n) }
        guard !ts.isEmpty else { return nil }
        let joined = ts.joined(separator: " ")
        func has(_ w: String) -> Bool { joined.range(of: "\\b" + NSRegularExpression.escapedPattern(for: w.lowercased()) + "\\b", options: .regularExpression) != nil }
        var score = [Int](repeating: 0, count: options.count), why = [String](repeating: "", count: options.count)
        // 只认硬证据：物品名（两个词以上，名单里有的）、人名地名（大写开头的词），普通词不算
        let items = options.map { o in ItemNames.all.filter { $0.contains(" ") && o.lowercased().contains($0.lowercased()) } }
        // 大写开头的词（句子开头那个不算；选项只有一两个词时，比如地名 “Ellinia”，开头那个也算）
        let caps = options.map { o -> Set<String> in
            let w = o.split { !$0.isLetter && $0 != "'" }.map(String.init)
            return Set((w.count <= 3 ? w : Array(w.dropFirst())).filter { $0.count >= 3 && $0.first!.isUppercase && $0.dropFirst().contains(where: \.isLowercase) })
        }
        for i in options.indices {
            let otherItems = Set(items.indices.filter { $0 != i }.flatMap { items[$0] })
            let ownItems = items[i].filter { !otherItems.contains($0) && has($0) }
            if !ownItems.isEmpty { score[i] += 3; why[i] = "任务卡上要的是 " + ownItems.joined(separator: "、") }
            let otherCaps = caps.indices.filter { $0 != i }.reduce(Set<String>()) { $0.union(caps[$1]) }
            let ownCaps = caps[i].subtracting(otherCaps).filter(has)
            if !ownCaps.isEmpty { score[i] += 2; if why[i].isEmpty { why[i] = "任务卡上写着 " + ownCaps.sorted().joined(separator: "、") } }
            let o = options[i].lowercased()
            let mom = o.range(of: "\\b(mom|mother|mum|mommy)\\b", options: .regularExpression) != nil
            let dad = o.range(of: "\\b(dad|father|daddy|papa)\\b", options: .regularExpression) != nil
            let herKid = joined.range(of: "\\bher (daughter|son|kid|child|children)\\b", options: .regularExpression) != nil
            let hisKid = joined.range(of: "\\bhis (daughter|son|kid|child|children)\\b", options: .regularExpression) != nil
            if mom, herKid, !hisKid { score[i] += 3; why[i] = "任务卡上写的是“她的孩子”" }
            if dad, hisKid, !herKid { score[i] += 3; why[i] = "任务卡上写的是“他的孩子”" }
            if mom, hisKid, !herKid { score[i] -= 3 }
            if dad, herKid, !hisKid { score[i] -= 3 }
        }
        // 名字选项（游戏里 Bettie / Batty / Betty，蓝色带下划线的字常认成 Dettie / patty / petty，2026-11-29）：
        // B、P、D 当同一个字母比，只有一个选项和卡上的名字完全一样、别的都不一样才算
        if score.allSatisfy({ $0 <= 0 }), options.allSatisfy({ $0.split(separator: " ").count <= 2 }) {
            func fold(_ s: [Character]) -> [Character] { s.map { "pdb".contains($0) ? "b" : "il1".contains($0) ? "l" : $0 } }
            let words = Set(joined.split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 }).map { fold(Array($0)) }
            let d = options.map { o -> Int in let a = fold(Fuzzy.normalize(o)); return words.map { Fuzzy.distance(a, $0, limit: 3) }.min() ?? 9 }
            let order = d.indices.sorted { d[$0] < d[$1] }
            if d[order[0]] == 0, d[order[1]] >= 1 { score[order[0]] = 2; why[order[0]] = "任务卡上的名字（识别把 B 认成 P/D 也算）" }
        }
        let order = score.indices.sorted { score[$0] > score[$1] }
        guard score[order[0]] >= 2, score[order[0]] - score[order[1]] >= 2 else { return nil }
        return (order[0], why[order[0]])
    }
}
