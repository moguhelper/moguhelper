// 在游戏小地图上标出下一个要去的点（门、隐藏门、NPC、怪多的地方）：红圈；不在小地图看得见的那一块里，就在边上画箭头写大概几屏远。
// 2026-11-30 用户：标在自己本来就在看的小地图上，看自己的黄点和红圈就会走，不用另看一张对不上的示意图。
// 和游戏画面上的方向箭头一样，是我们自己的透明窗口，鼠标点击直接穿过去，不碰游戏。
import AppKit
import SwiftUI
import TranslatorCore

@MainActor
final class MiniMarkModel: ObservableObject {
    struct Mark: Equatable {
        /// 小地图画面多大（点）、要标的点在画面里的位置（可能在画面外）
        var size: CGSize, at: CGPoint
        var text: String, hidden: Bool
        var inside: Bool { at.x >= 2 && at.y >= 2 && at.x <= size.width - 2 && at.y <= size.height - 2 }
    }
    @Published var mark: Mark?
}

struct MiniMarkView: View {
    @ObservedObject var model: MiniMarkModel
    @State private var on = false
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let m = model.mark {
                if m.inside {
                    Circle().stroke(Color.red, lineWidth: 2.5).frame(width: on ? 16 : 11, height: on ? 16 : 11)
                        .shadow(color: .black, radius: 0, x: 1, y: 1)
                        .position(m.at)
                    tag(m.hidden ? "隐藏门" : "这里").position(x: min(max(m.at.x, 22), m.size.width - 22), y: max(8, m.at.y - 15))
                } else {
                    let c = CGPoint(x: m.size.width / 2, y: m.size.height / 2)
                    let dx = m.at.x - c.x, dy = m.at.y - c.y
                    // 边上的落点：从中间朝目标的方向，碰到边（留 10 点）就停
                    let k = min((m.size.width / 2 - 10) / max(abs(dx), 0.01), (m.size.height / 2 - 10) / max(abs(dy), 0.01))
                    let p = CGPoint(x: c.x + dx * k, y: c.y + dy * k)
                    Image(systemName: "arrowtriangle.up.fill").font(.system(size: 13, weight: .black)).foregroundStyle(Color.red)
                        .shadow(color: .black, radius: 0, x: 1, y: 1)
                        .rotationEffect(.radians(atan2(dx, -dy)))
                        .position(p)
                        .opacity(on ? 1 : 0.55)
                    tag(Self.far(dx: dx, dy: dy)).position(x: min(max(p.x, 30), m.size.width - 30), y: p.y > c.y ? p.y - 14 : p.y + 14)
                }
            }
        }
        .frame(width: model.mark?.size.width ?? 10, height: model.mark?.size.height ?? 10, alignment: .topLeading)
        .onAppear { withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) { on = true } }
    }
    private func tag(_ t: String) -> some View {
        Text(t).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, 3).background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
    }
    /// 小地图 1 点 = 游戏 16 像素；一屏 800×600 游戏像素
    static func far(dx: Double, dy: Double) -> String {
        let sx = abs(dx) * 16 / 800, sy = abs(dy) * 16 / 600
        let s = max(sx, sy)
        let dir = (dy < -abs(dx) / 2 ? "上" : dy > abs(dx) / 2 ? "下" : "") + (dx < -abs(dy) / 2 ? "左" : dx > abs(dy) / 2 ? "右" : "")
        return "\(dir.isEmpty ? "" : dir + " ")" + (s < 1 ? "不到 1 屏" : "约 \(Int(s.rounded())) 屏")
    }
}

@MainActor
final class MiniMarkPanel {
    let panel = makePanel(clickThrough: true)
    init(_ model: MiniMarkModel) { panel.contentView = NSHostingView(rootView: MiniMarkView(model: model)) }
    /// rect：小地图画面在屏幕上的位置（左上原点的点坐标）
    func show(at rect: CGRect, level: NSWindow.Level) {
        let f = Coords.toAppKit(rect)
        if panel.frame != f { panel.setFrame(f, display: true) }
        if panel.level != level { panel.level = level }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
    func hide() { if panel.isVisible { panel.orderOut(nil) } }
}
