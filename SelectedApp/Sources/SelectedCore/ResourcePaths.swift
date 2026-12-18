import Foundation

/// 随包资源 / 工作目录的相对路径解析（只读）。
///
/// 统一走这里，避免各模块各写一份 Bundle / 当前目录的候选顺序。
public enum ResourcePaths {
    public static func candidates(_ relative: String) -> [String] {
        var out: [String] = []
        if let r = Bundle.main.resourceURL {
            out.append(r.appendingPathComponent(relative).path)
        }
        // 兜底：极端启动环境下 `resourceURL` 可能为空/偏移，直接用 bundleURL 拼 Contents/Resources 再试一次
        let alt = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources")
            .appendingPathComponent(relative).path
        if !out.contains(alt) { out.append(alt) }
        var base = FileManager.default.currentDirectoryPath
        for _ in 0..<3 {
            out.append(base + "/" + relative)
            base = (base as NSString).deletingLastPathComponent
        }
        return out
    }
}

/// 全市场行情覆盖率的阻断阈值（数据质量闸门）。
public enum DataQualityGate {
    /// 健康日覆盖率约 0.9996；单批失败（500/≈5224 ≈ 9.5%）会把覆盖率砸到 ≈0.90。
    /// 0.93 能抓住「至少一批整批失败」，又给正常停牌波动留出余量。
    public static let minQuoteCoverage = 0.93
}