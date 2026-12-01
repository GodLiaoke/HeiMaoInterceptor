import Foundation
import UIKit
import Combine
import NetworkExtension

/// DNS 防护（2.0.0）
///
/// 2.0 新增的第二条防护链路：系统级 DNS 描述文件（DoH）。
///   · 网页端 / App 内验证「机器码 + 卡密」，服务端按卡密剩余天数与权限等级
///     签发一条**独享令牌通道**（每人地址不同，到期自动失效）；
///   · 描述文件把系统 DNS 指向这条通道，不依赖 VPN 也能拦广告/跟踪域名；
///   · 本类负责签发、安装、以及**检测 DNS 服务是否真的加载成功**。
///
/// 检测分三层，缺一不可：
///   1. 偏好里能看到 DNS 设置（一键开启时写入的）
///   2. 解析专属探针域名，得到的地址与服务端下发的完全一致（证明系统 DNS 已切换）
///   3. 解析内置拦截探针，得到 0.0.0.0（证明规则确实生效）
///
/// 注意：VPN（隧道）运行时系统 DNS 由隧道接管，描述文件暂时不生效，
/// 这时状态显示为「待命」而不是「未加载」——避免把正常情况误报成故障。
final class DnsGuard: ObservableObject {

    static let shared = DnsGuard()

    // MARK: - 对外状态

    @Published var busy = false
    @Published var issued = false
    @Published var tier = ""
    @Published var perm = ""
    @Published var expiresAt: Date?
    @Published var dohURL = ""
    @Published var profileURL = ""
    @Published var probeHost = ""
    @Published var probeIP = ""
    @Published var blockHost = ""
    @Published var originIP = ""
    /// DoH 主机名（描述文件与一键开启都用它，不再把源站 IP 暴露给系统 DNS）
    @Published var dnsHost = ""
    @Published var token = ""

    /// 服务端视角：最近一次收到这台设备的解析请求
    @Published var lastSeen: Date?
    @Published var queries = 0
    @Published var blocked = 0

    /// 本机探测结果
    @Published var driverActive = false
    @Published var ruleActive = false
    @Published var probed = false
    @Published var probedAt: Date?

    @Published var message: String?

    private let cacheKey = "hm.dns.guard.v1"
    private let queue = DispatchQueue(label: "hm.dns.guard", qos: .utility)

    private struct Cache: Codable {
        var token: String
        var tier: String
        var perm: String
        var expires: Double
        var doh: String
        var profile: String
        var probeHost: String
        var probeIP: String
        var blockHost: String
        var origin: String
        var host: String?
    }

    init() {
        loadCache()
    }

    // MARK: - 签发 / 续签

    /// 用当前已激活的卡密换一份专属描述文件
    func issue(pin: String, code: String, completion: ((Bool) -> Void)? = nil) {
        guard !pin.isEmpty, !code.isEmpty else {
            message = "请先激活卡密"
            completion?(false)
            return
        }
        busy = true
        message = nil
        SecureChannel.post(Obfs.s(37),
                           params: ["code": code, "app_id": AppConfig.appId],
                           pin: pin) { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .failure(let err):
                    self.message = err.localizedDescription
                    completion?(false)

                case .success(let obj):
                    guard (obj["ok"] as? Bool) == true, let token = obj["token"] as? String else {
                        self.message = DnsGuard.text(for: (obj["error"] as? String) ?? "")
                        completion?(false)
                        return
                    }
                    self.apply(obj, token: token)
                    self.message = nil
                    completion?(true)
                }
            }
        }
    }

    /// 只拉状态（不改令牌），用于首页刷新与到期提示
    func refreshStatus(pin: String, code: String = "", completion: ((Bool) -> Void)? = nil) {
        guard !pin.isEmpty else { completion?(false); return }
        SecureChannel.post(Obfs.s(38),
                           params: ["code": code, "app_id": AppConfig.appId],
                           pin: pin) { [weak self] result in
            guard let self = self else { return }
            guard case .success(let obj) = result, (obj["ok"] as? Bool) == true else {
                DispatchQueue.main.async { completion?(false) }
                return
            }
            DispatchQueue.main.async {
                if let issued = obj["issued"] as? Bool, issued, let exp = DnsGuard.num(obj["expires_at"]) {
                    self.issued = true
                    self.expiresAt = Date(timeIntervalSince1970: exp)
                    self.tier = (obj["tier"] as? String) ?? self.tier
                    self.perm = (obj["perm"] as? String) ?? self.perm
                    if let ls = DnsGuard.num(obj["last_seen"]), ls > 0 {
                        self.lastSeen = Date(timeIntervalSince1970: ls)
                    }
                    self.queries = Int(DnsGuard.num(obj["queries"]) ?? 0)
                    self.blocked = Int(DnsGuard.num(obj["blocked"]) ?? 0)
                    if let h = obj["probe_host"] as? String { self.probeHost = h }
                    if let ip = obj["probe_ip"] as? String { self.probeIP = ip }
                    if let d = obj["doh_url"] as? String { self.dohURL = d }
                } else if let issued = obj["issued"] as? Bool, !issued {
                    self.issued = false
                }
                completion?(true)
            }
        }
    }

    private func apply(_ obj: [String: Any], token: String) {
        issued = true
        self.token = token
        tier = (obj["tier"] as? String) ?? "pro"
        perm = (obj["perm"] as? String) ?? "PRO 规则"
        dohURL = (obj["doh_url"] as? String) ?? ""
        profileURL = (obj["profile_url"] as? String) ?? ""
        probeHost = (obj["probe_host"] as? String) ?? ""
        probeIP = (obj["probe_ip"] as? String) ?? ""
        blockHost = (obj["block_host"] as? String) ?? ""
        originIP = (obj["origin_ip"] as? String) ?? ""
        dnsHost = (obj["dns_host"] as? String) ?? originIP
        if let exp = DnsGuard.num(obj["expires_at"]) {
            expiresAt = Date(timeIntervalSince1970: exp)
        }
        if let ls = DnsGuard.num(obj["last_seen"]), ls > 0 {
            lastSeen = Date(timeIntervalSince1970: ls)
        }
        queries = Int(DnsGuard.num(obj["queries"]) ?? 0)
        blocked = Int(DnsGuard.num(obj["blocked"]) ?? 0)
        saveCache(token: token)
    }

    // MARK: - 安装

    /// 打开描述文件下载页（Safari 下载 → 设置里安装）
    func openProfilePage() {
        guard let url = URL(string: profileURL) else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    /// 一键写入系统 DNS 设置（iOS 14+，不需要走描述文件）
    func enableOneTap(completion: ((Bool, String) -> Void)? = nil) {
        guard #available(iOS 14.0, *) else {
            completion?(false, "系统版本过低，请用描述文件方式安装")
            return
        }
        guard let url = URL(string: dohURL) else {
            completion?(false, "还没有签发专属通道")
            return
        }
        let server = dnsHost.isEmpty ? originIP : dnsHost
        guard !server.isEmpty else {
            completion?(false, "还没有签发专属通道")
            return
        }
        let manager = NEDNSSettingsManager.shared()
        manager.loadFromPreferences { [weak self] err in
            if let err = err {
                completion?(false, "读取 DNS 设置失败：\(err.localizedDescription)")
                return
            }
            let settings = NEDNSOverHTTPSSettings(servers: [server])
            settings.serverURL = url
            /* NEDNSSettingsManager.isEnabled 是只读属性：写入 dnsSettings 即视为启用，
               不能手动赋值（build 130 编译错误就是这一行）。 */
            manager.dnsSettings = settings
            manager.saveToPreferences { err in
                DispatchQueue.main.async {
                    if let err = err {
                        completion?(false, "开启失败：\(err.localizedDescription)。可以改用描述文件安装")
                    } else {
                        completion?(true, "已开启，系统会弹窗确认一次")
                    }
                }
            }
        }
    }

    /// 关闭一键写入的 DNS 设置（描述文件方式需要去设置里删）
    func disableOneTap(completion: ((Bool) -> Void)? = nil) {
        guard #available(iOS 14.0, *) else { completion?(false); return }
        let manager = NEDNSSettingsManager.shared()
        manager.removeFromPreferences { err in
            DispatchQueue.main.async { completion?(err == nil) }
        }
    }

    /// 本机是否已经写入过 DNS 设置（只反映一键开启这条路）
    func systemSettingsEnabled(completion: @escaping (Bool) -> Void) {
        guard #available(iOS 14.0, *) else { completion(false); return }
        NEDNSSettingsManager.shared().loadFromPreferences { err in
            let on = (err == nil) && NEDNSSettingsManager.shared().isEnabled
            DispatchQueue.main.async { completion(on) }
        }
    }

    // MARK: - 检测（DNS 驱动是否加载成功）

    /// 跑三层检测；VPN 运行时探针会被隧道接管，结果会标记为「待命」
    func probe(vpnActive: Bool, completion: ((Bool) -> Void)? = nil) {
        let host = probeHost
        let expect = probeIP
        let block = blockHost
        guard !host.isEmpty, !expect.isEmpty else {
            driverActive = false
            ruleActive = false
            probed = true
            probedAt = Date()
            completion?(false)
            return
        }
        queue.async { [weak self] in
            guard let self = self else { return }
            let got = DnsGuard.resolve(host)
            let gotBlock = block.isEmpty ? nil : DnsGuard.resolve(block)
            let active = (got == expect)
            let rule = (gotBlock == "0.0.0.0")
            DispatchQueue.main.async {
                self.driverActive = active
                self.ruleActive = rule
                self.probed = true
                self.probedAt = Date()
                if active {
                    self.message = nil
                } else if vpnActive {
                    self.message = "VPN 正在运行，系统 DNS 暂时由隧道接管；关闭 VPN 后描述文件自动接管"
                } else if got == nil {
                    self.message = "还没检测到专属 DNS：先安装描述文件，再点重新检测"
                } else {
                    self.message = "解析到了 \(got ?? "—")，和下发地址不一致 —— 可能装的是旧描述文件，删掉重装一次"
                }
                completion?(active)
            }
        }
    }

    /// 同步解析一个域名（走系统解析器，即当前生效的 DNS 设置）
    static func resolve(_ host: String) -> String? {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM,
                             ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil,
                             ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, nil, &hints, &res)
        guard rc == 0, let head = res else { return nil }
        defer { freeaddrinfo(head) }
        var p: UnsafeMutablePointer<addrinfo>? = head
        while let cur = p {
            if let sa = cur.pointee.ai_addr {
                var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, cur.pointee.ai_addrlen, &buf, socklen_t(buf.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: buf)
                    if !ip.isEmpty { return ip }
                }
            }
            p = cur.pointee.ai_next
        }
        return nil
    }

    // MARK: - 文案

    var statusTitle: String {
        if !issued { return "未开通" }
        if let exp = expiresAt, exp <= Date() { return "已到期" }
        if driverActive { return "已生效" }
        if let ls = lastSeen, Date().timeIntervalSince(ls) < 300 { return "已连接" }
        return "待安装"
    }

    var statusTintKey: String {
        if !issued { return "faint" }
        if let exp = expiresAt, exp <= Date() { return "amber" }
        if driverActive || (lastSeen.map { Date().timeIntervalSince($0) < 300 } ?? false) { return "mint" }
        return "amber"
    }

    var expireText: String {
        guard let exp = expiresAt else { return "—" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: exp)
    }

    var remainText: String {
        guard let exp = expiresAt else { return "—" }
        let s = Int(exp.timeIntervalSinceNow)
        if s <= 0 { return "已到期" }
        let d = s / 86400
        if d >= 1 { return "\(d) 天" }
        return "\(max(1, s / 3600)) 小时"
    }

    static func text(for code: String) -> String {
        switch code.lowercased() {
        case "card_not_activated": return "这张卡还没有在 App 里激活，先去激活再生成"
        case "card_pin_mismatch":  return "机器码和这张卡绑定的设备不一致"
        case "card_expired":       return "卡密已到期"
        case "card_revoked":       return "卡密已被封禁"
        case "card_wrong_app":     return "这张卡不属于黑猫拦截"
        case "app_disabled":       return "应用未启用"
        case "rate_limited":       return "请求太频繁，稍后再试"
        case "card_not_found":     return "卡密不存在"
        case "bad_pin":            return "设备码异常，请重装应用"
        default:                   return code.isEmpty ? "DNS 通道开通失败" : code
        }
    }

    // MARK: - 缓存

    private func saveCache(token: String) {
        self.token = token
        let c = Cache(token: token, tier: tier, perm: perm,
                      expires: expiresAt?.timeIntervalSince1970 ?? 0,
                      doh: dohURL, profile: profileURL,
                      probeHost: probeHost, probeIP: probeIP,
                      blockHost: blockHost, origin: originIP, host: dnsHost)
        if let data = try? JSONEncoder().encode(c) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    private func loadCache() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let c = try? JSONDecoder().decode(Cache.self, from: data) else { return }
        issued = true
        token = c.token
        tier = c.tier
        perm = c.perm
        expiresAt = c.expires > 0 ? Date(timeIntervalSince1970: c.expires) : nil
        dohURL = c.doh
        profileURL = c.profile
        probeHost = c.probeHost
        probeIP = c.probeIP
        blockHost = c.blockHost
        originIP = c.origin
        dnsHost = c.host ?? c.origin
    }

    func clear() {
        issued = false
        token = ""
        expiresAt = nil
        dohURL = ""
        profileURL = ""
        probeHost = ""
        probeIP = ""
        dnsHost = ""
        driverActive = false
        ruleActive = false
        probed = false
        lastSeen = nil
        UserDefaults.standard.removeObject(forKey: cacheKey)
    }

    static func num(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String, let d = Double(s) { return d }
        return nil
    }
}
