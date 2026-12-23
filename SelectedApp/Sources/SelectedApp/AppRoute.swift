import Foundation
import SelectedCore

/// 跨页联动路由（市场 8 页 ↔ 策略 / 详情 / 看板）。
/// 页面级状态通过静态槽位传递，`Page.select` 后目标页在首次出现时消费并清空。
@MainActor
enum IndustryConceptRoute {
    /// 待定位的范围（`industry` / `concept`，空 = 默认行业）
    static var pendingScope: String?
    /// 待高亮定位的板块代码（`BKxxxx`）
    static var pendingCode: String?

    static func open(scope: FundFlowRankScope, boardCode: String? = nil) {
        pendingScope = scope == .concept ? "concept" : "industry"
        pendingCode = boardCode
        Page.select(.industry)
    }

    static func consume() -> (scope: String?, code: String?) {
        let out = (pendingScope, pendingCode)
        pendingScope = nil
        pendingCode = nil
        return out
    }
}
