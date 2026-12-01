import SwiftUI
import UIKit

/// DNS 防护详情页（2.0.0）
///
/// 这里回答一个关键问题：**DNS 服务到底加载成功没有？**
/// 三条检测各自独立，任何一条不通都会给出具体原因，而不是笼统的「失败」。
struct DNSGuardView: View {

    @EnvironmentObject var model: AppModel
    @ObservedObject var dns = DnsGuard.shared
    @Environment(\.presentationMode) private var presentation

    @State private var systemEnabled = false
    @State private var checking = false
    @State private var toast: String?
    @State private var installedAt: Date?

    var body: some View {
        ZStack {
            AuroraBackground()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    header
                    statusCard
                    expireCard
                    addressCard
                    actionCard
                    checkCard
                    stepsCard
                    footer
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }

            if let t = toast {
                VStack {
                    ToastBubble(text: t)
                        .padding(.top, 8)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                        withAnimation(.easeOut(duration: 0.2)) { toast = nil }
                    }
                }
            }
        }
        .onAppear {
            installedAt = Date()
            refreshSystemState()
            runProbe()
            model.syncDns { }
        }
    }

    // MARK: - 区块

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                presentation.wrappedValue.dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(HK.text)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text("DNS 防护")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(HK.text)
                Text("DNS PROTECTION · 2.0")
                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                    .kerning(1.3)
                    .foregroundColor(HK.textFaint)
            }
            Spacer()
            GlassPill(text: statusText, icon: statusIcon, tint: statusTint)
        }
    }

    private var statusCard: some View {
        GlassCard(padding: 16, corner: 22) {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text("专属通道")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(HK.text)
                    Spacer()
                    Text(dns.perm.isEmpty ? "—" : dns.perm)
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                        .foregroundColor(HK.violet)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 7).fill(HK.violet.opacity(0.14)))
                }
                DividerLine()
                HStack(spacing: 10) {
                    DNSMetric(title: "到期", value: dns.expireText, tint: statusTint)
                    DNSMetric(title: "剩余", value: dns.remainText, tint: statusTint)
                    DNSMetric(title: "已拦截", value: "\(dns.blocked)", tint: HK.mint)
                }
                if let m = dns.message, !m.isEmpty {
                    Text(m)
                        .font(.system(size: 11.5, weight: .regular, design: .rounded))
                        .foregroundColor(HK.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 11).fill(HK.amber.opacity(0.09)))
                }
            }
        }
    }

    /// 到期提醒：卡密到期后通道停服，描述文件仍留在手机上会让整机解析失败
    private var expireCard: some View {
        GlassCard(padding: 14, corner: 20) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Image(systemName: expired ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(expired ? HK.amber : HK.textFaint)
                    Text(expired ? "通道已停止解析" : "到期后记得删掉描述文件")
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundColor(expired ? HK.amber : HK.text)
                    Spacer()
                }
                Text(expired
                     ? "卡密已到期，这条 DNS 通道已停止服务。描述文件还留在手机上，会让整台设备解析不了域名：打开 设置 → 通用 → VPN 与设备管理，删除「黑猫 DNS 防护」描述文件，网络立刻恢复。续费后回本页重新生成一份即可。"
                     : "卡密到期后这条通道会立即停止解析，但描述文件不会自己消失，留在手机上会让整台设备解析不了域名。到期请到 设置 → 通用 → VPN 与设备管理 删除它，网络马上恢复；续费后回本页重新生成一份就行。")
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundColor(expired ? HK.text : HK.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var addressCard: some View {
        GlassCard(padding: 16, corner: 22) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("专属 DNS 地址")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(HK.text)
                    Spacer()
                    Text("每张卡不同")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundColor(HK.textFaint)
                }
                Text(dns.dohURL.isEmpty ? "还没有签发，点下面「生成描述文件」" : dns.dohURL)
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .foregroundColor(dns.dohURL.isEmpty ? HK.textFaint : HK.textDim)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                if !dns.dohURL.isEmpty {
                    HStack(spacing: 8) {
                        GlassButton(title: "复制地址", icon: "doc.on.doc", tint: HK.cyan) {
                            UIPasteboard.general.string = dns.dohURL
                            toast = "已复制"
                        }
                        if let ls = dns.lastSeen {
                            Text("上次解析：\(timeText(ls))")
                                .font(.system(size: 10, weight: .regular, design: .rounded))
                                .foregroundColor(HK.textFaint)
                        }
                    }
                }
            }
        }
    }

    private var actionCard: some View {
        GlassCard(padding: 16, corner: 22) {
            VStack(spacing: 10) {
                GlassButton(title: dns.busy ? "签发中…" : (dns.issued ? "重新生成描述文件" : "生成描述文件"),
                            icon: "wand.and.stars", tint: HK.violet) {
                    guard model.license.isUsable() else {
                        toast = "请先激活卡密"
                        return
                    }
                    model.dnsIssue { ok in
                        toast = ok ? "已签发，接着安装描述文件" : (DnsGuard.shared.message ?? "签发失败")
                    }
                }
                HStack(spacing: 10) {
                    GlassButton(title: "下载描述文件", icon: "arrow.down.doc.fill", tint: HK.cyan) {
                        if dns.profileURL.isEmpty {
                            toast = "先点上面生成"
                        } else {
                            dns.openProfilePage()
                        }
                    }
                    GlassButton(title: "一键开启", icon: "bolt.fill", tint: HK.mint) {
                        dns.enableOneTap { ok, msg in
                            toast = msg
                            if ok { refreshSystemState(); DispatchQueue.main.asyncAfter(deadline: .now() + 2) { runProbe() } }
                        }
                    }
                }
                HStack(spacing: 10) {
                    GlassButton(title: checking ? "检测中…" : "重新检测", icon: "waveform.path.ecg", tint: HK.amber) {
                        runProbe()
                        model.syncDns { }
                    }
                    GlassButton(title: "关闭 DNS", icon: "xmark.circle", tint: HK.pink) {
                        dns.disableOneTap { ok in
                            toast = ok ? "已关闭系统 DNS 设置（描述文件请到系统设置里删除）" : "关闭失败，请到系统设置里手动删除"
                            refreshSystemState()
                        }
                    }
                }
            }
        }
    }

    private var checkCard: some View {
        GlassCard(padding: 16, corner: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Text("加载检测")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(HK.text)
                checkRow(ok: dns.driverActive || systemEnabled,
                         title: "DNS 服务驱动已加载",
                         detail: dns.driverActive ? "系统解析已走专属通道"
                               : (systemEnabled ? "系统 DNS 设置已写入" : "未检测到"))
                checkRow(ok: dns.ruleActive || dns.blocked > 0,
                         title: "拦截规则生效",
                         detail: dns.ruleActive ? "拦截探针返回 0.0.0.0"
                               : (dns.blocked > 0 ? "服务端已记录拦截" : "等待命中"))
                checkRow(ok: (dns.lastSeen.map { Date().timeIntervalSince($0) < 300 } ?? false),
                         title: "服务器已收到解析请求",
                         detail: dns.lastSeen.map { timeText($0) } ?? "还没有")
                if model.tunnelActive {
                    Text("VPN 正在运行：系统 DNS 暂时由隧道接管，关闭 VPN 后描述文件会自动接管。")
                        .font(.system(size: 10.5, weight: .regular, design: .rounded))
                        .foregroundColor(HK.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var stepsCard: some View {
        GlassCard(padding: 16, corner: 22) {
            VStack(alignment: .leading, spacing: 9) {
                Text("安装步骤")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(HK.text)
                step(1, "点「下载描述文件」，Safari 会提示已下载")
                step(2, "打开 设置 → 已下载描述文件 → 安装 → 输入锁屏密码")
                step(3, "回到这里点「重新检测」，第一条变绿就说明加载成功")
                step(4, "要关闭：设置 → 通用 → VPN 与设备管理 → 删除描述文件")
                Text("到期后通道自动停止解析；描述文件还在手机上时请手动删除（设置 → 通用 → VPN 与设备管理），删完网络立即恢复，续费后回本页重新生成即可。")
                    .font(.system(size: 10.5, weight: .regular, design: .rounded))
                    .foregroundColor(HK.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Text("令牌尾号 …" + String(dns.token.suffix(6)))
                .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                .foregroundColor(HK.textFaint)
            Text("DNS 只做域名解析拦截，不记录访问内容")
                .font(.system(size: 9.5, weight: .regular, design: .rounded))
                .foregroundColor(HK.textFaint.opacity(0.75))
        }
    }

    // MARK: - 组件

    private func checkRow(ok: Bool, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(ok ? HK.mint : HK.textFaint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(ok ? HK.text : HK.textDim)
                Text(detail)
                    .font(.system(size: 10.5, weight: .regular, design: .rounded))
                    .foregroundColor(HK.textFaint)
            }
            Spacer()
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(n)")
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .foregroundColor(HK.violet)
                .frame(width: 18, height: 18)
                .background(Circle().fill(HK.violet.opacity(0.15)))
            Text(text)
                .font(.system(size: 11.5, weight: .regular, design: .rounded))
                .foregroundColor(HK.textDim)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: - 逻辑

    /// 通道是否已过期（服务端到期即停服）
    private var expired: Bool {
        if let exp = dns.expiresAt, exp <= Date() { return true }
        return false
    }

    private var statusText: String { dns.statusTitle }

    private var statusIcon: String {
        switch dns.statusTintKey {
        case "mint":  return "checkmark.shield.fill"
        case "amber": return "exclamationmark.shield.fill"
        default:      return "shield.slash.fill"
        }
    }

    private var statusTint: Color {
        switch dns.statusTintKey {
        case "mint":  return HK.mint
        case "amber": return HK.amber
        default:      return HK.textFaint
        }
    }

    private func refreshSystemState() {
        dns.systemSettingsEnabled { on in systemEnabled = on }
    }

    private func runProbe() {
        checking = true
        dns.probe(vpnActive: model.tunnelActive) { _ in checking = false }
    }

    private func timeText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }
}

private struct DNSMetric: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundColor(HK.textFaint)
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(0.045)))
    }
}
