import Foundation

/// 5 分钟 bar（行情数据模型，供分时/K线序列使用）。
public struct MinuteBar: Sendable {
    public var day: String = ""
    public var time: String = ""       // "HH:MM"
    public var open: Double = 0
    public var high: Double = 0
    public var low: Double = 0
    public var close: Double = 0
    public var volume: Double = 0

    public init() {}
    public init(json: [String: Any]) {
        func num(_ k: String) -> Double {
            if let d = json[k] as? Double { return d }
            if let i = json[k] as? Int { return Double(i) }
            if let s = json[k] as? String { return Double(s) ?? 0 }
            return 0
        }
        day = (json["day"] as? String) ?? ""
        time = (json["time"] as? String) ?? ""
        open = num("open"); high = num("high"); low = num("low")
        close = num("close"); volume = num("volume")
    }
}
