// 全部任务体检：每张 OSMS 卡按“刚看到 / 接了东西都齐了”跑一遍任务模型和带路（和面板用的是同一套），列出可疑的。
// quick-test 跑它，清单写进 private/docs/任务体检.txt，逐条看、逐条修，不用等玩家在游戏里撞上。
import Foundation

public enum QuestAudit {
    public static func run(pack: MoguPack) -> [String: [String]] {
        var issues: [String: [String]] = [:]
        func add(_ k: String, _ t: String) { issues[k, default: []].append(t) }
        let arcs = Set(QuestCards.cards.compactMap(\.arc))
        for c in QuestCards.cards where c.id.hasPrefix("osms.") {
            let t = c.title
            let fresh = QuestState.make(QuestSeen(title: t, text: t, accepted: false))
            if fresh.title != t { add("标题认成别的任务", "\(t) → \(fresh.title)") }
            var prog: [String: [Int]] = [:]
            for st in c.steps { if let w = st.what, let n = st.n { prog[w] = [n, n] } }
            // 职业任务按发任务的人定职业（四个职业同名）
            JobName.current = QuestCards.jobNpcs.first { $0.value.contains(c.start?.npc ?? "") || $0.value.contains(c.end?.npc ?? "") }?.key
            defer { JobName.current = nil }
            let done = QuestState.make(QuestSeen(title: t, text: t, accepted: true, progress: prog))
            if let f = done.turnIn {
                if WalkNav.npcGoal(f, pack: pack, from: nil) == nil { add("交给的人地图上找不到", "\(t) → \(f.npc)（\(f.place ?? "?")）") }
            } else { add("不知道交给谁", t) }
            if let g = fresh.giver {
                if WalkNav.npcGoal(g, pack: pack, from: nil) == nil, !g.npc.localizedCaseInsensitiveContains("board") { add("发任务的人地图上找不到", "\(t) → \(g.npc)（\(g.place ?? "?")）") }
            } else { add("不知道谁发", t) }
            if !c.steps.isEmpty, done.ready != .yes { add("东西都齐了却不算能交", t) }
            if c.steps.isEmpty != done.talkOnly { add("只要说话判断不一致", t) }
            for st in c.steps {
                guard let w = st.what else { continue }
                if st.do == "kill" {
                    if !MobIndex.isMob(w) { add("要打的怪资料里没有", "\(t)：\(w)") }
                    else if WalkNav.stepGoal(QuestStep(kind: .kill, what: w, need: st.n, src: .card), pack: pack, from: nil) == nil { add("要打的怪带不去", "\(t)：\(w)") }
                } else {
                    if ItemNames.kind(w) == nil { add("要的东西物品名单里没有", "\(t)：\(w)") }
                    if let q = done.steps.first(where: { $0.what == w }), q.given == nil, WalkNav.stepGoal(q, pack: pack, from: nil) == nil {
                        add("要的东西不知道去哪弄（玩家捡到过才知道）", "\(t)：\(w)")
                    }
                }
            }
            if arcs.contains(t), QuestCards.cards.contains(where: { $0.arc == t && $0.title != t }) { add("任务名也是任务线名（窗口标题容易认混）", t) }
        }
        return issues
    }
    public static func report(_ r: [String: [String]]) -> String {
        var out = "任务体检 \(Date())：\(QuestCards.cards.filter { $0.id.hasPrefix("osms.") }.count) 张卡\n"
        for k in r.keys.sorted() {
            let list = r[k]!.map { "- " + $0 }.joined(separator: "\n")
            out += "\n## \(k)（\(r[k]!.count)）\n" + list + "\n"
        }
        return out
    }
}
