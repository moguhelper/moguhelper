// 查路线、查掉落：数据包（随程序附带的地图连接）+ 自己捡到过的东西
// 导入、导出 .mogu（经验分享）2026-11-30 用户定删掉：地图全用数据包，自己记的地图不用了，分享的文件里只剩掉落
import AppKit
import SwiftUI
import TranslatorCore

@MainActor
final class PackStore: ObservableObject {
    struct Item: Identifiable { var id: String, pack: MoguPack }
    @Published private(set) var packs: [Item] = []
    static let bundledId = "攻略整理（随程序附带）"
    init() {
        if let u = Bundle.main.url(forResource: "GuideMaps", withExtension: "mogu"), let d = try? Data(contentsOf: u), let p = try? MoguPack.read(d) {
            packs.append(Item(id: Self.bundledId, pack: p))
            trace("pack: 随程序附带的地图连接 \(p.maps.count) 张图")
        } else { trace("pack: 没找到随程序附带的地图连接 GuideMaps.mogu") }
    }
}

struct PackView: View {
    @ObservedObject var store: PackStore
    @ObservedObject var maps: MapCollectModel
    @ObservedObject var exp: ExpMonitor
    @State private var query = ""
    @State private var goal: String?
    var nav: NavModel? = nil
    private var own: MoguPack {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return MoguPack(maps: maps.maps, drops: exp.hunt.maps.mapValues { $0.drops }, npcs: maps.met.maps.mapValues { $0.mapValues(\.list) }, day: f.string(from: Date()))
    }
    private func name(_ p: MoguPack, _ k: String) -> String { p.maps[k].map { "\($0.name)（\($0.street)）" } ?? k }
    private func zh(_ n: String) -> String { ItemNames.zh(n).map { "\($0) \(n)" } ?? n }
    var body: some View {
        let mine = own, all = MoguPack.merged(own: mine, store.packs.map(\.pack))
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let items = Set(all.drops.values.flatMap(\.keys)).filter { q.isEmpty || zh($0).lowercased().contains(q) }.sorted()
        let places = all.maps.keys.filter { q.isEmpty || name(all, $0).lowercased().contains(q) }.sorted { name(all, $0) < name(all, $1) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(all.maps.count) 张图 · \(Set(all.drops.values.flatMap(\.keys)).count) 种东西").font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            Text("地图和门来自 OSMS Data Explorer（CC BY 4.0，@ohmi 整理），有改动；东西在哪捡到过是你自己打怪时记的。").font(.system(size: 10)).foregroundStyle(.secondary)
            Divider()
            TextField("搜地图或东西（英文名）", text: $query)
            if let g = goal {
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text("去 \(name(all, g))").font(.system(size: 12, weight: .bold)); Spacer(); if let nav { Button("画面上带路") { nav.setWalk(goal: .init(label: "去 \(name(all, g))", map: g)) }.controlSize(.mini) }; Button("关闭") { goal = nil }.controlSize(.mini) }
                    if let c = maps.current {
                        if let r = all.route(from: c, to: g) {
                            if r.isEmpty { Text("你就在这里。") }
                            ForEach(Array(r.enumerated()), id: \.offset) { i, s in Text("\(i + 1). \(s.text)") }
                        } else { Text("资料里查不到从这里去那里的路。") }
                    } else { Text("还不知道你在哪：把小地图展开，站一会儿。") }
                }.font(.system(size: 12)).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.1)))
            }
            List {
                Section("东西在哪捡到过") {
                    ForEach(items, id: \.self) { n in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(zh(n)).font(.system(size: 12, weight: .medium))
                            ForEach(all.places(n).prefix(4), id: \.key) { p in
                                HStack { Text("\(name(all, p.key)) ×\(p.n)").font(.system(size: 11)).foregroundStyle(.secondary); Spacer(); Button("怎么走") { goal = p.key }.controlSize(.mini) }
                            }
                        }
                    }
                }
                Section("地图") {
                    ForEach(places, id: \.self) { k in
                        HStack { Text(name(all, k)).font(.system(size: 12)); Spacer(); if k == maps.current { Text("现在在这里").font(.system(size: 10)).foregroundStyle(.secondary) } else { Button("怎么走") { goal = k }.controlSize(.mini) } }
                    }
                }
            }
        }.padding(12).frame(minWidth: 460, minHeight: 480)
    }
}
