import Foundation

// MARK: - 自选**库行**实体（`SQLiteReader` 的读取结果）

/// 自选分组行（≡ `SQLiteReader.watchGroups()` 元素）
public struct WatchGroupRow: JSONEntity {
    public let json: JSONValue
    public init(_ json: JSONValue) { self.json = json }

    public static let declaredKeys: Set<String> = ["id", "name", "stock_count", "holding_count"]

    public var id: Int { json.integer("id") }
    public var name: String { json.str("name") }
    public var nameDash: String { json.strOrDash("name") }
    public var stockCount: Int { json.integer("stock_count") }
    /// 组内标记为持仓的只数
    public var holdingCount: Int { json.integer("holding_count") }
}

/// 自选列表行（≡ `SQLiteReader.watchlist()` 元素）
public struct WatchItemRow: JSONEntity {
    public let json: JSONValue
    public init(_ json: JSONValue) { self.json = json }

    public static let declaredKeys: Set<String> = [
        "code", "name", "added_at", "group_id", "is_holding",
        "cost_price", "shares",
    ]

    public var code: String { json.str("code") }
    public var name: String { json.str("name") }
    /// 展示名：名称为空时回落代码（视图里的既有口径）
    public var displayName: String { name.isEmpty ? code : name }
    public var addedAt: String { json.str("added_at") }
    public var groupId: Int { json.integer("group_id", 1) }
    public var isHoldingRaw: Int { json.integer("is_holding") }
    public var isHolding: Bool { isHoldingRaw == 1 }
    /// 成本价；未填时库里是 `NULL` → 读取层折成 **0**（不是 nil）
    public var costPrice: Double { json.num("cost_price") }
    public var shares: Double { json.num("shares") }
}