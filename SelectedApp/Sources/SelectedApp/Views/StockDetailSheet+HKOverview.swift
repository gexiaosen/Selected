import SwiftUI
import SelectedCore

// MARK: - 港股个股概览（复用全球概览组件；数据源东财 stock/get secid=116.<5位代码>）

extension StockDetailSheet {
    /// 港股个股的东财 secid：`116.<5位数字>`，仅对 5 位港股代码生效。
    var hkOverviewSecid: String? {
        guard isHKStockDetail else { return nil }
        let d = StockQuotes.digits(code)
        guard d.count == 5, d.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return "116.\(d)"
    }

    var hkOverviewTab: some View {
        GlobalOverviewSection(
            detail: globalDetail,
            code: fullCode,
            note: "港股个股 · 东财公开接口（延迟展示）",
            loading: globalDetailLoading,
            failed: globalDetailFailed
        ) {
            Task { await loadHKGlobalDetail(force: true) }
        }
    }

    @MainActor
    func loadHKGlobalDetail(force: Bool = false) async {
        guard !globalDetailLoading else { return }
        if globalDetail != nil && !force { return }
        guard let secid = hkOverviewSecid else {
            globalDetailFailed = true
            return
        }
        globalDetailLoading = true
        globalDetailFailed = false
        let targetCode = code
        let fetched = await Task.detached(priority: .utility) {
            GlobalMarketSource.fetchDetail(secid: secid)
        }.value
        guard !Task.isCancelled, targetCode == code else {
            globalDetailLoading = false
            return
        }
        globalDetail = fetched
        globalDetailFailed = fetched == nil
        globalDetailLoading = false
    }
}