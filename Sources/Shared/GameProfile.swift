import Foundation

/// 游戏专属适配（2.1.0）
///
/// 六选一，单选。选中后随 rules/manifest、rules/download 一起报给服务端（`game` 参数），
/// 服务端按 game 合并下发对应的规则包。
///
/// 服务端「没有该游戏的专属规则集」时（game 为空 / 没配），会自动回落通用包，
/// 所以客户端这边永远是「正常选中、正常开启」，不显示「空」「未配置」。
enum GameProfile: String, CaseIterable {

    case wyqy  = "wyqy"    // 无畏契约
    case sjzgf = "sjzgf"   // 三角洲国服
    case wzry  = "wzry"    // 王者荣耀
    case hpjy  = "hpjy"    // 和平精英
    case yhtj  = "yhtj"    // 萤火突击
    case aqtw  = "aqtw"    // 暗区突围

    var title: String {
        switch self {
        case .wyqy:  return "无畏契约"
        case .sjzgf: return "三角洲国服"
        case .wzry:  return "王者荣耀"
        case .hpjy:  return "和平精英"
        case .yhtj:  return "萤火突击"
        case .aqtw:  return "暗区突围"
        }
    }
}

/// 选择结果的持久化（UserDefaults）
final class GameProfileStore {

    static let shared = GameProfileStore()
    private static let key = "heimao.game.profile"
    private init() {}

    var selected: GameProfile? {
        get {
            guard let raw = UserDefaults.standard.string(forKey: GameProfileStore.key) else { return nil }
            return GameProfile(rawValue: raw)
        }
        set {
            if let g = newValue {
                UserDefaults.standard.set(g.rawValue, forKey: GameProfileStore.key)
            } else {
                UserDefaults.standard.removeObject(forKey: GameProfileStore.key)
            }
        }
    }

    /// 传给服务端的 game 参数；未选择时为空串（= 通用规则）
    var gameParam: String { selected?.rawValue ?? "" }
}
