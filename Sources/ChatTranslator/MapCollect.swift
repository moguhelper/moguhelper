// 认图、定位：小地图标题、一行标题、NPC 名牌、见过的怪。地图和门只用数据包（自己走图记地图 2026-11-30 起整个删掉）
import AppKit
import SwiftUI
import TranslatorCore

@MainActor
final class MapCollectModel: ObservableObject {
    @Published private(set) var maps: [String: WalkedMap] = [:]
    @Published private(set) var current: String? { didSet { if let a = oldValue, let b = current, a != b { onMove?(a, b) } } }
    /// 从一张图到了另一张（坐车记账用：跳到不相邻的图）
    var onMove: ((String, String) -> Void)?
    private let collector: MapCollector
    private let dir: URL
    private var busy = false, rect: CGRect?, lastFind = Date.distantPast
    private var ocrPrint = 0, ocrTries = 0

    init() {
        dir = dataDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 地图只用数据包：自己记的读花了反而带错路（用户 2026-11-30 定）；collector.maps 只是这次走过的图（认图用），不存
        collector = MapCollector(maps: [:]); maps = [:]
        met = (try? Data(contentsOf: metURL)).flatMap { try? JSONDecoder().decode(NpcBook.self, from: $0) } ?? NpcBook()
        // 小地图坐标校准（每张图量出来的偏差）：只有数字
        if let d = try? Data(contentsOf: calibURL), let v = try? JSONDecoder().decode([String: [Double]].self, from: d) {
            collector.calib = v.compactMapValues { $0.count == 3 ? ($0[0], $0[1], Int($0[2])) : nil }
        }
        mobs = (try? Data(contentsOf: mobsURL)).flatMap { try? JSONDecoder().decode(MobSeen.self, from: $0) } ?? MobSeen()
    }

    /// 导入资料里的图（认花的标题按它纠正）
    /// 迷宫这次进图走到第几个
    func mazeDone(for k: String, pack: MoguPack) -> Int? {
        if let d = collector.mazeDone, d.k == k { return d.seq }
        // 没用过传送点：按现在站的地方推一次，记住
        guard let x = spot?.x, let y = spot?.y, let w = WalkNav.mazeNext(pack, map: k, at: (x, y), done: nil), let n = w.seq else { return nil }
        collector.guessMaze(k, done: n - 1)
        trace("collect: 迷宫推断走到第 \(n - 1) 个，下一个去 \(w.id)")
        return n - 1
    }
    /// 资料里看得见的门的整图位置（和带路用的同一套坐标）
    /// 小地图画面在游戏窗口里的位置（左上原点的点，含标题栏）。画标记用
    private(set) var miniCanvas: CGRect?
    /// 整图位置 → 小地图画面里的点（这张图刚按形状对上过才给）
    func toMini(_ x: Double, _ y: Double) -> CGPoint? { guard !noMiniMap, let k = current else { return nil }; return collector.toMini(k, x: x, y: y) }
    /// 小地图原图（图 key → 原图编号），定位时按形状对
    func setMiniRefs(_ mm: [String: String]) {
        guard collector.miniRef == nil, !mm.isEmpty else { return }
        collector.miniRef = { k in guard let n = mm[k] else { return nil }; return MainActor.assumeIsolated { MiniMapOriginals.shared.ref(n) } }
        trace("collect: 有小地图原图编号的图 \(mm.count) 张（按形状对位置）")
    }
    func setDoors(_ d: @autoclosure () -> [String: [CGPoint]], npcs n: @autoclosure () -> [String: [CGPoint]], warps wp: @autoclosure () -> [String: [Warp]] = [:]) {
        if collector.warpSpots.isEmpty { let v = wp(); if !v.isEmpty { collector.warpSpots = v; trace("collect: 资料里有图内传送点的图 \(v.count) 张") } }
        if collector.doorSpots.isEmpty { let v = d(); if !v.isEmpty { collector.doorSpots = v; trace("collect: 资料里有门位置的图 \(v.count) 张（蓝圈对门定位）") } }
        if collector.npcSpots.isEmpty { let v = n(); if !v.isEmpty { collector.npcSpots = v; trace("collect: 资料里有 NPC 位置的图 \(v.count) 张（绿点对 NPC 定位）") } }
    }
    private var anchorLog = "", matchLogKey = "", matchLogN = -1, ringLogN = -1
    func setReference(_ l: [(String, (String, String))], widths: @autoclosure () -> [String: Double] = [:], heights: @autoclosure () -> [String: Double] = [:], links: @autoclosure () -> [String: [WalkedExit]] = [:]) {
        if collector.links.isEmpty { let v = links(); if !v.isEmpty { collector.links = v; trace("collect: 资料里的门连接 \(v.count) 张图（标题认花了按相邻的图猜）") } }
        if let s = collector.learnedSx { trace("collect: \(s.k) 整图比画面多 \(Int(s.v)) 点（自己走出来的；资料推的 \(s.hint.map { String(Int($0)) } ?? "无")）"); collector.learnedSx = nil }
        // 宽度要单独补：参考图可能先从别处设好了（21:30 那版因此一直没用上）
        if collector.widths.isEmpty { let w = widths(); if !w.isEmpty { collector.widths = w; trace("collect: 资料里有整图宽度的图 \(w.count) 张") } }
        if collector.heights.isEmpty { let h = heights(); if !h.isEmpty { collector.heights = h; trace("collect: 资料里有整图高度的图 \(h.count) 张") } }
        guard l.count != collector.reference.count else { return }
        var d: [String: (street: String, name: String)] = [:]
        for (k, v) in l { d[k] = (v.0, v.1) }
        collector.reference = d
        trace("collect: 资料里的图 \(d.count) 张，认花的标题按它纠正")
    }
    private var titleAt = Date(), titleReads = 0
    // MARK: 室内图（小地图收起，只有一行标题）
    private var oneLineSeen: (String, Date)?
    /// known：自己走过的、导入资料里有的街道（防止认花的标题当成新图）
    func titleLine(_ lines: [String], known: Set<String>) {
        guard let t = lines.lazy.compactMap({ MapCollector.oneLine($0) }).first else { lineLog("collect: 一行标题读到 \(lines)，不像“街道 : 图名”"); return }
        guard known.contains(MapCollector.streetKey(t.street)) else { lineLog("collect: 一行标题街道 \(t.street) 不在已知街道里（\(known.count) 条），不认"); return }
        // 资料里全部地图的名字都有：对不上的是读花了，不当新图记（2026-11-30 “Magic LibraryworLo” 被当成新图，带路说连不到）
        guard collector.knows(street: t.street, name: t.name) else {
            if unknownLine != t.name { unknownLine = t.name; trace("collect: 一行标题读到 \(t.street) : \(t.name)，资料里没有，不认") }
            return
        }
        let id = t.street + ":" + t.name
        // 连着两次读到一样的才算；和资料里的图名一字不差的读一次就算（2026-11-30 用户嫌进门后 2 秒多才出隐藏门图）
        let exact = collector.reference[MapCollector.key(t.street, t.name)]?.name == t.name
        if !exact { guard let o = oneLineSeen, o.0 == id, Date().timeIntervalSince(o.1) < 8 else { oneLineSeen = (id, Date()); return } }
        let changed = collector.enterTitle(street: t.street, name: t.name)
        lineStable = !changed
        if changed {
            enteredAt = Date(); meFx = nil; maps = collector.maps; current = collector.current
            trace(String(format: "collect: 室内图（一行标题）在 %@，小地图不见后 %.1f 秒认出%@", t.name, Date().timeIntervalSince(noMiniAt), exact ? "（和资料一字不差，读一次就算）" : "")); onChange?(); onMe?()
        }
    }

    private var titleCutMissing = false, unknownLine = "", lastLineLog = ""
    /// 一行标题没认的原因：变了才记
    private func lineLog(_ l: String) { if l != lastLineLog { lastLineLog = l; trace(l) } }
    /// 室内图：左上角只有一行“街道 : 图名”，按宽的截一块读
    private func oneLinePass(_ locator: GameWindowLocator, _ g: GameWindowInfo, _ client: OCRClient, _ win: CGRect) async {
        // 刚换图、还没认定时 0.4 秒读一次；认定了 2 秒一次
        guard Date().timeIntervalSince(lineAt) > (lineStable ? 2 : 0.4) else { return }
        lineAt = Date()
        let r = CGRect(x: 0, y: 28, width: 320, height: 80).intersection(win)
        guard let full = await withTimeout(2, { await locator.capture(g, rect: r, outputScale: 2) }) else { lineLog("collect: 一行标题截图失败"); onNotice?(client.notice); return }
        // 只识别 WORLD 等按钮左边的白框（按钮上的字会粘到图名后面：“Magic LibraryworLo”）
        let end = MapCollector.titleTextEnd(full, scale: 2)
        let img = end.flatMap { full.cropping(to: CGRect(x: 0, y: 0, width: $0, height: full.height)) } ?? full
        if (end == nil) != titleCutMissing { titleCutMissing = end == nil; trace("collect: 一行标题 \(end.map { "按 WORLD 按钮切到 \($0 / 2) 点" } ?? "没找到 WORLD 按钮，整块识别")") }
        guard let lines = await withTimeout(3, { client.recognize(img) }) else { lineLog("collect: 一行标题识别没回（子进程忙/超时）"); onNotice?(client.notice); return }
        onNotice?(nil)
        titleLine(lines.map(\.text), known: knownStreets?() ?? [])
    }

    // MARK: 每张图有哪些怪（没有怪物资料时）
    @Published private(set) var mobs = MobSeen()
    private var calibURL: URL { dir.appendingPathComponent("小地图校准.json") }
    private func saveCalib() {
        let v = collector.calib.mapValues { [$0.sx, $0.sy, Double($0.n)] }
        if let d = try? JSONEncoder().encode(v) { try? d.write(to: calibURL, options: .atomic) }
    }
    private var mobsURL: URL { dir.appendingPathComponent("mymobs.json") }
    private var mobAt = Date.distantPast
    private func saveMobs() { if let d = try? JSONEncoder().encode(mobs) { try? d.write(to: mobsURL, options: .atomic) } }
    /// 任务追踪框里某个目标在这张图涨了 n：是怪就记“这张图打了 n 只”；是东西、知道谁掉的，就记“这张图有那种怪”
    func gained(_ name: String, _ n: Int) {
        guard let key = steadyMap else { return }
        let tip = QuestTips.mob(name)
        let mob: String, kills: Int
        if tip == name || tip == nil && mobs.known(name) != nil { mob = name; kills = n }
        else if let m = tip { mob = m; kills = 0 }
        else { return }
        mobs.killed(mob, map: key, n: kills); saveMobs(); onChange?()
        trace("collect: \(key) 有 \(mob)（追踪框 \(name) +\(n)）")
    }
    /// 打怪时怪头上的 “Lv. 5 Stump”
    private var mobLogAt = Date.distantPast, mobDumps = 0
    /// 自己宠物的名字（学到的）
    private var pets = Set(UserDefaults.standard.stringArray(forKey: "petNames") ?? []), petSeen: [String: Int] = [:]
    private func mobPass(_ img: CGImage, key: String, _ client: OCRClient) async {
        // 自己的名牌那一块抹掉（怪贴着自己时会读成一行）
        var skip: CGRect?, mine: CGPoint?
        if let shape = TagShape.make(playerName()), let c = await Task.detached(operation: { shape.spot(img, scale: 2) }).value {
            let hw = Double(shape.w + 10) , hh = Double(shape.h + 8)
            mine = c
            skip = CGRect(x: Double(c.x) * Double(img.width) - hw, y: Double(c.y) * Double(img.height) - hh, width: hw * 2, height: hh * 2)
        }
        let cut = skip
        let w = await Task.detached(operation: { MobTags.isolate(img, skip: cut) }).value
        guard let w else { if Date().timeIntervalSince(mobLogAt) > 30 { mobLogAt = Date(); trace("collect: 怪物名牌 白字太少或太多，没识别") }; return }
        guard let lines = await withTimeout(3, { client.recognize(w) }), collector.current == key else { return }
        // 调试：CT_DEBUG_DUMP 时，读到 “Lv” 的那几帧存下截图和挑出的白字（各留 10 张轮换）
        if let dir = ProcessInfo.processInfo.environment["CT_DEBUG_DUMP"], lines.contains(where: { $0.text.range(of: "^L[vV]?[.,:]? ?[0-9]", options: .regularExpression) != nil }) {
            for (n, im) in [("mob-raw", img), ("mob-white", w)] {
                if let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: dir + "/\(n)-\(mobDumps % 10).png") as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(d, im, nil); CGImageDestinationFinalize(d) }
            }
            mobDumps += 1
            trace("collect: 怪物名牌 存图 \(mobDumps) \(lines.map(\.text).filter { $0.range(of: "^L[vV]?[.,:]? ?[0-9]", options: .regularExpression) != nil })")
        }
        // 只记像名牌的几行（带 Lv 或数字的），不记别的
        if Date().timeIntervalSince(mobLogAt) > 10 {
            mobLogAt = Date()
            let l = lines.map(\.text).filter { $0.count <= 30 && $0.range(of: "L[vV]|[0-9]", options: .regularExpression) != nil }
            trace("collect: 怪物名牌 识别 \(lines.count) 行，像的 \(l.prefix(6))")
        }
        var changed = false
        let known = Array(Set(mobs.maps.values.flatMap(\.keys)))
        // 宠物名：老在自己名牌旁边、不带 Lv 的白字名牌，看到 4 次就当宠物名（和自己的名牌叠在一起时找不到自己，不学）
        if let c = mine {
            for l in lines where MobTags.parse(l.text) == nil {
                let t = l.text.trimmingCharacters(in: .whitespaces)
                guard NpcTags.name(t) != nil, t != playerName(), !pets.contains(t) else { continue }
                let dx = ((l.minX + l.maxX) / 2 - Double(c.x)) * Double(img.width) / 2, dy = ((l.minY + l.maxY) / 2 - Double(c.y)) * Double(img.height) / 2
                guard abs(dx) < 160, abs(dy) < 40 else { continue }
                petSeen[t, default: 0] += 1
                if petSeen[t]! >= 4 { pets.insert(t); UserDefaults.standard.set(pets.sorted(), forKey: "petNames"); trace("collect: 认成宠物名 \(t)（不当怪）") }
            }
        }
        for t in MobTags.read(lines, known: known, skip: [playerName()] + pets.sorted()) where mobs.saw(t.name, lv: t.lv, map: key, at: Date(), sure: t.sure) { changed = true; trace("collect: \(key) 有 Lv.\(t.lv) \(t.name)") }
        if changed { saveMobs(); onChange?() }
    }

    // MARK: 没有地图资料时带路
    /// 路过时看到的 NPC
    @Published private(set) var met = NpcBook()
    private var metURL: URL { dir.appendingPathComponent("mynpcnames.json") }
    /// 自己在小地图画面里的左右位置，小地图有多宽（点）
    private(set) var meFx: Double?, meAt = Date.distantPast
    /// 在整张小地图里的位置
    var spot: (x: Double?, y: Double?)? { Date().timeIntervalSince(meAt) < 3 ? collector.spot : nil }
    private(set) var viewW = 0.0
    private var tagAt = Date.distantPast
    var playerName: () -> String = { "" }
    var onMe: (() -> Void)?
    /// 对话框、任务窗口开着：名牌会被切掉半个，不看
    var covered: () -> Bool = { false }
    private func saveMet() { if let d = try? JSONEncoder().encode(met) { try? d.write(to: metURL, options: .atomic) } }
    /// 和 NPC 说话：他就在旁边
    func talked(_ raw: String) {
        guard let n = NpcTags.name(raw), let k = steadyMap, let x = meFx, Date().timeIntervalSince(meAt) < 5 else { return }
        if met.see(n, map: k, fx: x, ax: spot?.x, ay: spot?.y, at: Date(), talk: true) { trace("collect: 说过话的 NPC \(n) 在 \(k) \(x)"); saveMet() }
    }
    /// 每 4 秒看一眼画面里的黄字名牌（NPC）；每 2.5 秒看一眼怪物名牌
    private func tagTick(_ locator: GameWindowLocator, _ g: GameWindowInfo, _ client: OCRClient, indoor: Bool = false) async {
        guard !covered(), let key = steadyMap else { return }
        let npcDue = Date().timeIntervalSince(tagAt) > 4 && (indoor || meFx != nil && viewW > 20 && Date().timeIntervalSince(meAt) < 1.5)
        let mobDue = !indoor && Date().timeIntervalSince(mobAt) > 2.5
        guard npcDue || mobDue else { return }
        let win = g.frameTopLeft.size, name = playerName()
        // 标题栏下面到聊天框上面；左上角小地图、右上角任务追踪里的黄字不是名牌，靠名字格式和两次位置一样挡掉
        let r = CGRect(x: 0, y: 28, width: win.width, height: win.height - 28 - 150)
        guard r.height > 200, let img = await withTimeout(2, { await locator.capture(g, rect: r, outputScale: 2) }) else { return }
        if mobDue { mobAt = Date(); await mobPass(img, key: key, client) }
        guard npcDue, collector.current == key else { return }
        let me = indoor ? nil : meFx
        tagAt = Date()
        let here = spot
        guard let shape = TagShape.make(name),
              let mine = await Task.detached(operation: { shape.spot(img, scale: 2) }).value,
              let y = await Task.detached(operation: { NpcTags.isolate(img) }).value,
              let lines = await withTimeout(3, { client.recognize(y) }), collector.current == key else { return }
        var changed = false
        var seen: [String: (dx: Double, dy: Double)] = [:]
        defer { tagsOnScreen = (seen, Date(), key) }
        for l in lines {
            guard l.confidence >= 0.5, let n = NpcTags.name(l.text) else { continue }
            let dx = ((l.minX + l.maxX) / 2 - Double(mine.x)) * r.width, dy = ((l.minY + l.maxY) / 2 - Double(mine.y)) * r.height
            seen[n] = (dx, dy)
            guard let me else { continue }
            if met.see(n, map: key, fx: me + dx / 16 / viewW, ax: here?.x.map { $0 + dx / 16 }, ay: here?.y.map { $0 + dy / 16 }, at: Date()) { changed = true; trace("collect: 路过 NPC \(n) 在 \(key)") }
        }
        if changed { saveMet(); onChange?() }
    }

    /// 上一次看名牌时画面里有哪些 NPC（相对自己的点数）
    private var tagsOnScreen: (tags: [String: (dx: Double, dy: Double)], at: Date, map: String)?
    /// 这个 NPC 的名牌刚才就在画面里（6 秒内、同一张图）
    func screenTag(_ n: String) -> (dx: Double, dy: Double)? {
        guard let s = tagsOnScreen, Date().timeIntervalSince(s.at) < 6, s.map == collector.current else { return nil }
        return s.tags[n]
    }
    /// 刚才画面里的全部名牌（6 秒内、同一张图）：没有小地图时拿资料里有位置的 NPC 推自己在哪
    func screenTags() -> [String: (dx: Double, dy: Double)] {
        guard let s = tagsOnScreen, Date().timeIntervalSince(s.at) < 6, s.map == collector.current else { return [:] }
        return s.tags
    }
    /// 现在稳稳在哪张图（刚换图 3 秒内为 nil）
    private var enteredAt = Date()
    var steadyMap: String? { Date().timeIntervalSince(enteredAt) > 3 ? collector.current : nil }
    var onChange: (() -> Void)?

    /// 识别卡住 / 还没准备好时的原因（任务助手认不出地图时显示），好了给 nil
    var onNotice: ((String?) -> Void)?
    /// 自己走过的、资料里有的街道（室内一行标题只认这些，防止认花的当成新图）
    var knownStreets: (() -> Set<String>)?
    private var lineAt = Date.distantPast
    /// 画面上没找到小地图窗口（收起成一行标题，或这张图本来就没有小地图）
    private(set) var noMiniMap = false
    /// 一行标题读到的就是现在这张图（不用急着再读）
    private var lineStable = false, noMiniAt = Date()

    /// 每 0.5 秒一次：截小地图那一块；标题变了才识别文字。找不到小地图窗口（室内只有一行标题）时每 2 秒读一次那行标题
    func tick(locator: GameWindowLocator, g: GameWindowInfo, client: OCRClient) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let win = CGRect(origin: .zero, size: g.frameTopLeft.size)
        if rect == nil || Date().timeIntervalSince(lastFind) > 3 {
            lastFind = Date()
            guard let small = await withTimeout(2, { await locator.capture(g, rect: win, outputScale: 1) }) else { return }
            rect = await Task.detached { MiniMap.find(in: small, scale: 1) }.value
        }
        // 室内图没有小地图：也看名牌（只看 NPC），带路靠画面里认得的 NPC 推自己在哪（2026-11-30 Magic Library 找不到隐藏门）
        if (rect == nil) != noMiniMap { noMiniMap = rect == nil; lineStable = false; noMiniAt = Date(); if !noMiniMap { titleAt = Date(); titleReads = 0 }; trace("collect: 小地图\(noMiniMap ? "没找到，读一行标题" : "找到了")") }
        guard let b = rect else { await oneLinePass(locator, g, client, win); await tagTick(locator, g, client, indoor: true); return }
        let area = CGRect(x: b.minX - 4, y: b.minY - 2, width: b.width + 8, height: 320).intersection(win)
        guard let img = await withTimeout(2, { await locator.capture(g, rect: area, outputScale: 2) }) else { return }
        // 标题文字：左边约 42 点是地区图标
        let title = CGRect(x: (b.minX - area.minX + 44) * 2, y: (b.minY - area.minY + 22) * 2, width: (b.width - 50) * 2, height: 44 * 2)
        // 按形状对放在后台算（整张找要几十毫秒）：用现在这张图的原图，上次对上的附近先找，找不到再整张
        let k0 = collector.current, ref = k0.flatMap { collector.miniRef?($0) }, near = collector.nearHit.flatMap { $0.k == k0 ? (ox: $0.ox, oy: $0.oy) : nil }
        guard let s = await Task.detached(operation: { () -> MapSample? in
            guard var s = MiniMap.sample(img, scale: 2, title: title) else { return nil }
            if let k0, let ref, let pix = s.pix, s.me != nil {
                var h = MiniMatch.locate(pix, in: ref, near: near) ?? (near != nil ? MiniMatch.locate(pix, in: ref) : nil)
                // 小地图放得下整张图（不会滚）：原图就画在窗口正中，位置是定的，不用对形状（暗图对不出形状也一样准，2026-11-30 穷举）
                if h == nil, ref.w <= pix.w, ref.h <= pix.h { h = MiniMatch.Hit(ox: -(pix.w - ref.w) / 2, oy: -(pix.h - ref.h) / 2, score: 0, second: .infinity) }
                s.hit = (k0, h)
            }
            return s
        }).value else { lastFind = .distantPast; return }
        miniCanvas = CGRect(x: area.minX + s.origin.x, y: area.minY + s.origin.y, width: s.view.width, height: s.view.height)
        let now = Date()
        if collector.needsTitle(s) {
            if s.titlePrint != ocrPrint {
                ocrPrint = s.titlePrint; ocrTries = 0; titleAt = now; titleReads = 0
                // 小地图窗口的宽度跟着地名长短变：标题变了先重新量，按旧宽度截会少半截（“Tree Dungeon, Forest Up”），量出来不一样就等下一帧
                lastFind = Date()
                guard let small = await withTimeout(2, { await locator.capture(g, rect: win, outputScale: 1) }) else { ocrPrint = 0; return }
                let r = await Task.detached { MiniMap.find(in: small, scale: 1) }.value
                if r == nil || abs(r!.minX - b.minX) > 1 || abs(r!.minY - b.minY) > 1 || abs(r!.width - b.width) > 1 { rect = r; ocrPrint = 0; return }
            }
            // 认不出的（被挡住、有动画）试 6 次就算了，别一直占着识别
            // 鼠标压在标题上会读短（“Tree Dungeon, Forest Up”）：先不读
            let m = NSEvent.mouseLocation, top = NSScreen.screens.first?.frame.maxY ?? 0
            let onTitle = CGRect(x: g.frameTopLeft.minX + b.minX, y: g.frameTopLeft.minY + b.minY, width: b.width, height: 72).insetBy(dx: -30, dy: -30).contains(CGPoint(x: m.x, y: top - m.y))
            if !onTitle, ocrTries < 6, let c = MiniMap.titleImage(img, rect: title) {
                // 子进程忙（在读经验、金币）返回空：不算一次，下一下再试
                if let l = await withTimeout(3, { client.recognize(c) }) {
                    ocrTries += 1; titleReads += 1
                    if let t = MapCollector.parseTitle(l) {
                        collector.setTitle(s.titlePrint, street: t.street, name: t.name)
                        if let g = collector.guessed { trace("collect: 标题认花了「\(g.read)」，按相邻的图猜是 \(g.key)"); collector.guessed = nil }
                    }
                    else if ocrTries == 6 { trace("collect: 标题认了 6 次没认出 \(l.map(\.text))") }
                }
            }
        }
        let was = collector.current
        let fed = collector.feed(s, at: now)
        if collector.current != was {
            enteredAt = now; meFx = nil
            trace(String(format: "collect: 换图 → %@，看到新标题后 %.1f 秒认出（读了 %d 次）", collector.current ?? "?", now.timeIntervalSince(titleAt), titleReads))
        }
        if let m = s.me, s.view.width > 0, !collector.needsTitle(s) { meFx = Double(m.x / s.view.width); viewW = Double(s.view.width); meAt = now } else if now.timeIntervalSince(meAt) > 3 { meFx = nil }
        current = collector.current; onMe?()
        if let u = collector.warpUsed {
            collector.warpUsed = nil
            trace("collect: 用了图内传送 \(u.k) \(u.path)\(u.trap ? "（陷阱，回起点）" : "")")
            maps = collector.maps
        }
        // 按形状对：每 20 次记一行（对上几次、没对上几次、最近一次差多少），换图时也记
        let ms = collector.matchStats
        if ms.ok + ms.miss > 0, ms.ok + ms.miss != matchLogN, (ms.ok + ms.miss) % 20 == 0 || ms.k != matchLogKey {
            matchLogKey = ms.k; matchLogN = ms.ok + ms.miss
            trace("collect: 按形状对 \(ms.k) 对上 \(ms.ok) 次、没对上 \(ms.miss) 次\(ms.last.map { String(format: "，最近偏移 %d,%d 差 %.2f（第二像 %.2f）", $0.ox, $0.oy, $0.score, $0.second) } ?? "")")
        }
        if let e = collector.exitCheck {
            collector.exitCheck = nil
            let ref = collector.reference; let n = { (k: String) in ref[k]?.name ?? k }
            trace(String(format: "collect: 定位核对·进门 %@ → %@：进门前 %.1f 秒算的位置离资料里的门 左右 %+.0f 上下 %+.0f 格（1 格 = 游戏 16 像素）", n(e.from), n(e.to), e.age, e.dx, e.dy))
        }
        let rc = collector.ringCheck
        if rc.n > 0, rc.n / 20 != ringLogN { ringLogN = rc.n / 20
            let c = collector.calibration(ms.k)
            trace(String(format: "collect: 定位核对·蓝圈 %d 次（已按这张图的校准 %+.1f,%+.1f 修正）：还差 左右 %+.1f 上下 %+.1f 格，最多差 %.1f 格；已校准 %d 张图", rc.n, c.x, c.y, rc.sx / Double(rc.n), rc.sy / Double(rc.n), rc.max, collector.calib.count))
            saveCalib()
        }
        if let p = collector.pinned {
            collector.pinned = nil
            trace("collect: 从 \(p.from) 进来，按门校准位置 \(Int(p.x)),\(Int(p.y))（滚动推的是 \(p.was.map { "\($0.x.map { String(Int($0)) } ?? "?"),\($0.y.map { String(Int($0)) } ?? "?")" } ?? "无")）")
        }
        if let a = collector.anchored { let l = "\(a.k) \(Int(a.dx)),\(Int(a.dy))"; if l != anchorLog { anchorLog = l; trace("collect: 蓝圈绿点对上 \(a.k) 画面偏移 \(l)（看到 \(a.n) 个参照）") } }
        if fed {
            maps = collector.maps; current = collector.current
            onChange?()
            trace("collect: 在 \(current.flatMap { maps[$0]?.name } ?? "?")，共 \(maps.count) 张，走通 \(maps.values.reduce(0) { $0 + $1.walked }) 个门")
        }
        await tagTick(locator, g, client)
    }
}

/// 打怪记录：每张图的效率、捡到什么、可能是谁掉的
struct HuntView: View {
    @ObservedObject var exp: ExpMonitor
    @ObservedObject var maps: MapCollectModel
    /// 这张图见过的怪（掉落可能是谁掉的）
    private func mobs(_ k: String) -> [String] { maps.mobs.list(k).map(\.name) }
    var body: some View {
        let rows = exp.hunt.maps.filter { $0.value.minutes > 0 || !$0.value.drops.isEmpty }.sorted { rate($0.value.exp, $0.value) > rate($1.value.exp, $1.value) }
        VStack(alignment: .leading, spacing: 8) {
            Text("按每小时经验从高到低。捡到什么、捡了几个是自己看到的；“谁掉的”是推测：同一样东西在几张图都捡到，就看那几张图共有哪种怪。别人丢的、任务给的也会算进来。").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if rows.isEmpty { Text("还没有记录。开着经验统计和地图采集，打几分钟怪、捡点东西就有了。") }
            List(rows, id: \.key) { k, v in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(maps.maps[k]?.name ?? k).font(.system(size: 12, weight: .bold))
                        Spacer()
                        Text("\(v.minutes) 分钟").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    if v.minutes >= 3 { Text("经验 \(rate(v.exp, v))/h · 金币 \(rate(v.mesos, v))/h\((v.potion ?? 0) > 0 ? "（药水 -\(rate(v.potion!, v))/h，净 \(rate(v.mesos - v.potion!, v))/h）" : "") · 约 \(rate(v.kills, v) / 60)只/min").font(.system(size: 11)).monospacedDigit() }
                    else { Text("打了不到 3 分钟，先不算效率").font(.system(size: 11)).foregroundStyle(.secondary) }
                    if !v.drops.isEmpty {
                        let x = exp.book.value(v.drops)
                        Text("捡到的东西卖店约值 \(x.mesos)" + (x.unknown > 0 ? "（还有 \(x.unknown) 种还不知道卖价）" : "")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    ForEach(v.drops.sorted { ($0.value, $1.key) > ($1.value, $0.key) }, id: \.key) { n, c in
                        let s = exp.hunt.sources(of: n, mobs: mobs)
                        HStack(spacing: 6) { ItemIconView(name: n, fallback: " ").frame(width: 34, height: 32); Text("\(ItemNames.zh(n) ?? n) ×\(c)" + (s.isEmpty ? "" : s.count == 1 ? "　可能是 \(NavDB.shared.mobName(s[0])) 掉的" : "　" + s.prefix(4).map { NavDB.shared.mobName($0) }.joined(separator: "、") + " 之一")).font(.system(size: 10)).foregroundStyle(.secondary) }.padding(.leading, 14)
                    }
                }
            }
        }.padding(12).frame(minWidth: 460, minHeight: 420)
    }
    private func rate(_ n: Int, _ m: HuntMap) -> Int { m.minutes > 0 ? n * 60 / m.minutes : 0 }
}
