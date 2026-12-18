import Foundation
import SwiftUI
import Observation
import SelectedCore

/// 全局状态维护：数据源自检与连接失效。
extension Store {
    /// 数据源自检：原生直探数据源（后台线程执行）。
    func runSelftest() {
        guard !busy.contains("selftest") else { return }
        busy.insert("selftest")
        Task.detached(priority: .utility) { [weak self] in
            let json = JSONValue(DataSelfTest.selftest())
            await MainActor.run {
                guard let self else { return }
                self.busy.remove("selftest")
                self.lastSelftestAt = Date()
                self.selftestReport = json
                ToastCenter.shared.show("数据源检测完成", style: .info)
            }
        }
    }

    /// 1 小时定时自检
    func startSelftestLoop() {
        guard selftestTimer == nil else { return }
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.runSelftest() }
        }
        RunLoop.main.add(t, forMode: .common)
        selftestTimer = t
    }

    /// 应用启动后 8 秒做首次自检
    func scheduleInitialSelftest() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            await MainActor.run {
                guard let self, self.selftestReport == nil else { return }
                self.runSelftest()
            }
        }
    }

    /// 丢弃全部长连接与目录缓存，下次访问按当前 `DataDirectory.resolve()` 重新解析。
    static func invalidateAllDataConnections() {
        DataConnections.closeAll()
    }
}
