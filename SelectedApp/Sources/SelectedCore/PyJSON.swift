import Foundation

public enum PyJSON {
    /// `str()` 等价：整数保持整数形态、浮点保留 ".0"、布尔输出 True/False。
    ///
    /// ⚠ 必须看 `objCType` 而不是 `NSNumber.description`：
    /// `NSNumber(7.0).description` 是 "7"，而这里要 "7.0"。
    public static func numStr(_ v: Any) -> String {
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "True" : "False" }
            let t = String(cString: n.objCType)
            if t == "d" || t == "f" { return floatStr(n.doubleValue) }
            return String(n.int64Value)
        }
        if let s = v as? String { return s }
        return String(describing: v)
    }

    /// `repr(float)` 等价（整数值保留 ".0"）
    public static func floatStr(_ d: Double) -> String {
        if d == d.rounded(), abs(d) < 1e16 { return String(format: "%.1f", d) }
        return String(d)
    }

    /// `json.dumps(obj, ensure_ascii=False)` 等价。
    ///
    /// ⚠ 不用 `JSONSerialization`：它把 Double 3.0 写成 `3`（整数形态），落库后再读回
    /// 就变成 int —— 参数中心的文案（"振幅上限(15.0)%"）与库内口径都会跟着漂，
    /// 这里显式保留浮点形态。键序按字典序（语义等价）。
    public static func encode(_ v: Any) -> String {
        if let d = v as? [String: Any] {
            let body = d.keys.sorted().map { "\"\(escape($0))\": \(encode(d[$0]!))" }
            return "{" + body.joined(separator: ", ") + "}"
        }
        if let a = v as? [Any] {
            return "[" + a.map { encode($0) }.joined(separator: ", ") + "]"
        }
        if v is NSNull { return "null" }
        if let s = v as? String { return "\"\(escape(s))\"" }
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            let t = String(cString: n.objCType)
            if t == "d" || t == "f" {
                // ⚠ 非有限值必须写成 `null`，不能写 `inf` / `nan`（2026-10-16 审查 B2）：
                //   `floatStr(.infinity)` 得到 "inf" —— 那是**非法 JSON**。
                //   而本函数写的是 `*_json` TEXT 列（stocks_json / deep_info_json / …），
                //   一个非有限值就让**整列 payload 读不回来**：
                //   `parseJSON` 解析失败 → `jdict()/jarray()` 返 `[:]`/`[]` →
                //   那一行的分数照常显示、深度信息卡却整块空白，且日志零痕迹。
                let d = n.doubleValue
                return d.isFinite ? floatStr(d) : "null"
            }
            return String(n.int64Value)
        }
        return "\"\(escape(String(describing: v)))\""
    }

    /// 转义：非 ASCII 原样保留（ensure_ascii=False），仅转义 JSON 必需字符
    private static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count + 2)
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if ch.value < 0x20 {
                    out += String(format: "\\u%04x", ch.value)
                } else {
                    out.unicodeScalars.append(ch)
                }
            }
        }
        return out
    }
}
