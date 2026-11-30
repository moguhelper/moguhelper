// 精准翻译设置（用户 2026-11-30 定）：聊天翻译标题栏的“精准翻译”按钮、菜单栏都能打开。
// 用户自己填 DeepSeek 的 API 密钥、自己打开；默认关，关着时完全用本机翻译。密钥存在本机钥匙串，不写日志、不上传别处。
import AppKit
import SwiftUI
import Security
import TranslatorCore

/// 钥匙串：只存这一个密钥
enum KeyStore {
    private static var service: String { (Bundle.main.bundleIdentifier ?? "app.moguhelper") + ".deepseek" }
    static func load() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func save(_ key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(q as CFDictionary)
        guard !key.isEmpty else { return }
        var add = q; add[kSecValueData as String] = Data(key.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// 精准翻译开没开、密钥：启动时读出来交给 CloudMT
@MainActor
final class CloudSettings: ObservableObject {
    static let shared = CloudSettings()
    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "cloudMT"); apply() } }
    @Published var key: String
    @Published var testing = false
    @Published var testResult: String?
    var onChange: (() -> Void)?
    private init() {
        enabled = UserDefaults.standard.bool(forKey: "cloudMT")
        key = KeyStore.load() ?? ""
        apply()
    }
    var on: Bool { enabled && !key.isEmpty }
    func apply() {
        CloudMT.enabled = enabled
        CloudMT.key = key.isEmpty ? nil : key
        CloudMT.log = { trace($0) }
        onChange?()
    }
    func saveKey() {
        key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        KeyStore.save(key)
        trace("mt: 精准翻译密钥已\(key.isEmpty ? "删除" : "保存")（存在钥匙串）")
        apply()
    }
    /// 用一句聊天试一下密钥能不能用
    func test() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { testResult = "先填密钥"; return }
        testing = true; testResult = nil
        Task {
            let t0 = Date()
            let r = await CloudMT.translate("full sry frend, jpt for kpq?", key: k, timeout: 10)
            testing = false
            if let r { testResult = "能用（\(Int(Date().timeIntervalSince(t0) * 1000)) 毫秒）：full sry frend, jpt for kpq? → \(r)" }
            else { testResult = "不能用：\(CloudMT.lastNote ?? "没有结果")" }
            trace("mt: 精准翻译测试 \(r != nil ? "成功" : "失败 \(CloudMT.lastNote ?? "")")")
        }
    }
}

/// 设置窗口：和侧边面板一样的冒险岛样式（浅蓝灰底、白底卡片蓝标题条、蓝按钮），固定浅色
struct CloudSettingsView: View {
    @ObservedObject var s: CloudSettings
    var body: some View {
        WidgetCard(title: "精准翻译（DeepSeek）") {
            Text("默认用本机翻译，不联网。打开精准翻译后，词表翻不了的聊天句子会发送到 DeepSeek 翻译（只发文字，不发截图），玩家口语、缩写、黑话翻得准很多。")
                .font(.system(size: 12)).foregroundStyle(Color.mText).fixedSize(horizontal: false, vertical: true)
            Text("需要你自己的 DeepSeek API 密钥，费用从你的 DeepSeek 账户扣。网络不通、密钥不对或余额不足时自动改回本机翻译。")
                .font(.system(size: 11)).foregroundStyle(Color.mSub).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text("API 密钥").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.mText)
                SecureField("sk-…", text: $s.key)
                    .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.mText)
                    .padding(.horizontal, 6).frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.mEdge, lineWidth: 1))
                    .onSubmit { s.saveKey() }
                Button { s.saveKey() } label: { MapleButtonLabel(title: "保存") }.buttonStyle(.plain)
                Button { s.saveKey(); s.test() } label: { MapleButtonLabel(title: s.testing ? "测试中…" : "测试", pressed: s.testing) }
                    .buttonStyle(.plain).disabled(s.testing)
            }
            if let r = s.testResult {
                Text(r).font(.system(size: 11)).foregroundStyle(Color(nsColor: r.hasPrefix("能用") ? Maple.done : Maple.warn)).fixedSize(horizontal: false, vertical: true)
            }
            Link("没有密钥？去 DeepSeek 开放平台申请", destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                .font(.system(size: 12)).foregroundStyle(Color(nsColor: Maple.rgb(26, 106, 170)))
            let can = !s.key.isEmpty || s.enabled
            Button { if can { s.enabled.toggle() } } label: {
                HStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 2).fill(Color.white)
                        RoundedRectangle(cornerRadius: 2).strokeBorder(Color.mEdge, lineWidth: 1)
                        if s.enabled { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Color(nsColor: Maple.done)) }
                    }.frame(width: 15, height: 15)
                    Text("打开精准翻译").font(.system(size: 12, weight: .semibold)).foregroundStyle(can ? Color.mText : Color.mSub)
                    if !can { Text("（先填密钥）").font(.system(size: 11)).foregroundStyle(Color.mSub) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Text("密钥只存在这台电脑的钥匙串里。").font(.system(size: 11)).foregroundStyle(Color.mSub)
        }
        .padding(10)
        .frame(width: 440)
        .background(Color(nsColor: Maple.face))
    }
}
