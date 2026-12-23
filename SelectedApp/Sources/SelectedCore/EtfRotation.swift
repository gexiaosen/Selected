import Foundation

// MARK: - 周频 ETF 动量轮动 v1.0（核心规则与回测）

/// 策略标的池中的一只 ETF。
public struct EtfRotationPoolItem: Sendable, Equatable {
    /// 带市场前缀的代码（腾讯接口口径）：`sh510300` / `sz159915`
    public let symbol: String
    public let name: String

    /// 6 位交易代码（界面展示用）
    public var code: String { String(symbol.dropFirst(2)) }

    public init(symbol: String, name: String) {
        self.symbol = symbol
        self.name = name
    }
}

/// 策略标的池：39 只股票 ETF（宽基 9 + 行业/主题 30）+ 防守 511010 国债ETF。
///
/// ⚠ 池子与规则是策略定义的一部分，**不是可调参数**：改池子/改窗口 = 换策略，
///   回测结论与历史信号都不再适用（设计方案见 `docs/策略调优/etf轮动/周频ETF动量轮动-设计方案.md`）。
public enum EtfRotationPool {
    /// 宽基 9 只
    public static let broad: [EtfRotationPoolItem] = [
        .init(symbol: "sh510300", name: "沪深300ETF"),
        .init(symbol: "sh510500", name: "中证500ETF"),
        .init(symbol: "sh510050", name: "上证50ETF"),
        .init(symbol: "sz159915", name: "创业板ETF"),
        .init(symbol: "sh588000", name: "科创50ETF"),
        .init(symbol: "sh512100", name: "中证1000ETF"),
        .init(symbol: "sh510880", name: "红利ETF"),
        .init(symbol: "sz159949", name: "创业板50ETF"),
        .init(symbol: "sz159901", name: "深证100ETF"),
    ]

    /// 行业 / 主题 30 只
    public static let sector: [EtfRotationPoolItem] = [
        .init(symbol: "sh512480", name: "半导体ETF"),
        .init(symbol: "sz159995", name: "芯片ETF"),
        .init(symbol: "sh512010", name: "医药ETF"),
        .init(symbol: "sh512170", name: "医疗ETF"),
        .init(symbol: "sh512880", name: "证券ETF"),
        .init(symbol: "sh512000", name: "券商ETF"),
        .init(symbol: "sh512800", name: "银行ETF"),
        .init(symbol: "sh512660", name: "军工ETF"),
        .init(symbol: "sh515030", name: "新能源车ETF"),
        .init(symbol: "sh515790", name: "光伏ETF"),
        .init(symbol: "sh515220", name: "煤炭ETF"),
        .init(symbol: "sh512400", name: "有色金属ETF"),
        .init(symbol: "sz159928", name: "消费ETF"),
        .init(symbol: "sh512690", name: "酒ETF"),
        .init(symbol: "sz159996", name: "家电ETF"),
        .init(symbol: "sh512980", name: "传媒ETF"),
        .init(symbol: "sh512720", name: "计算机ETF"),
        .init(symbol: "sh515050", name: "5G通信ETF"),
        .init(symbol: "sh512200", name: "房地产ETF"),
        .init(symbol: "sh515880", name: "通信ETF"),
        .init(symbol: "sh516160", name: "新能源ETF"),
        .init(symbol: "sz159869", name: "游戏ETF"),
        .init(symbol: "sh516950", name: "基建ETF"),
        .init(symbol: "sh515170", name: "食品饮料ETF"),
        .init(symbol: "sh512580", name: "环保ETF"),
        .init(symbol: "sh515210", name: "钢铁ETF"),
        .init(symbol: "sh515000", name: "科技ETF"),
        .init(symbol: "sh512760", name: "半导体设备ETF"),
        .init(symbol: "sz159611", name: "电力ETF"),
        .init(symbol: "sh512070", name: "证券保险ETF"),
    ]

    /// 股票 ETF 池（39 只，动量打分的候选）
    public static var equity: [EtfRotationPoolItem] { broad + sector }

    /// 防守资产：国债ETF
    public static let defense = EtfRotationPoolItem(symbol: "sh511010", name: "国债ETF")

    /// 市场闸门基准：沪深300ETF
    public static let benchmark = EtfRotationPoolItem(symbol: "sh510300", name: "沪深300ETF")

    /// 全部需要拉日线的标的（39 股票 + 1 防守 = 40；基准已在其中）
    public static var all: [EtfRotationPoolItem] { equity + [defense] }

    private static let names: [String: String] = {
        var m: [String: String] = [:]
        for item in all { m[item.symbol] = item.name }
        return m
    }()

    public static func name(_ symbol: String) -> String {
        names[symbol] ?? symbol
    }

    private static let byCode: [String: EtfRotationPoolItem] = {
        var m: [String: EtfRotationPoolItem] = [:]
        for item in all { m[item.code] = item }
        return m
    }()

    /// 按 6 位代码查标的池成员（自选持仓里的代码是 6 位）
    public static func item(code: String) -> EtfRotationPoolItem? {
        byCode[code]
    }
}

/// 固定规则参数（v1.0，不开放调参）
public enum EtfRotationRule {
    /// 动量回看交易日数
    public static let lookback = 60
    /// 动量排名取前 N 名等权
    public static let topN = 3
    /// 市场闸门均线窗口（沪深300ETF 收盘 > MA120 才开闸）
    public static let gateWindow = 120
    /// 年化波动估计窗口（日收益样本标准差 × √252）
    public static let volWindow = 20
    /// 目标年化波动（股票仓位 = min(1, 20% / σ)）
    public static let targetVol = 0.20
    /// 单边交易成本：佣金万 0.8（免 5 最低收费），ETF 无印花税，未含滑点
    public static let cost = 0.00008
    /// 回测起点
    public static let backtestStart = "2018-01-02"
    /// 日线缓存的最早日期（回测起点前需 ≥120 日均线预热）
    public static let historyStart = "2017-01-01"
}

/// ETF 日线（前复权）。
public struct EtfRotationBar: Sendable, Equatable {
    public let day: String
    public let open: Double
    public let high: Double
    public let low: Double
    public let close: Double
    public let volume: Double
    public let amount: Double

    public init(day: String, open: Double, high: Double, low: Double,
                close: Double, volume: Double, amount: Double) {
        self.day = day
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
        self.amount = amount
    }
}

/// 一期调仓信号（可 JSON 落库）。
///
/// 语义：`date` 收盘算出的目标持仓，**下一交易日开盘执行**。
/// 闸门关 → 100% 国债ETF；闸门开 → 动量前 3 等权 × 波动率目标缩放，
/// 缩放后剩余仓位给国债ETF。
public struct EtfRotationSignal: Codable, Sendable, Equatable {
    public struct Pick: Codable, Sendable, Equatable {
        public let symbol: String
        public let name: String
        /// 60 日涨幅（百分数，如 `12.3` 表示 +12.3%）
        public let momentumPct: Double
        /// 目标权重（0–1，已含波动率缩放后的股票总仓位）
        public let weight: Double
        /// 信号日收盘价（前复权，供参考金额/份数估算）
        public let close: Double

        public init(symbol: String, name: String, momentumPct: Double,
                    weight: Double, close: Double) {
            self.symbol = symbol
            self.name = name
            self.momentumPct = momentumPct
            self.weight = weight
            self.close = close
        }
    }

    /// 信号计算日（该日收盘）
    public let date: String
    /// 市场闸门：沪深300ETF 收盘 ≥ MA120 为开
    public let gateOn: Bool
    public let shClose: Double
    public let shMA: Double
    /// 沪深300ETF 收盘相对 MA120 的偏离（%，负 = 在均线下方）
    public let shGapPct: Double
    /// 入选组合的估计年化波动（%）；闸门关或空仓时 nil
    public let sigmaPct: Double?
    /// 股票总仓位（0–1）
    public let equityWeight: Double
    /// 国债ETF 仓位（0–1）
    public let defenseWeight: Double
    /// 信号日国债ETF 收盘价
    public let defenseClose: Double
    /// 入选的股票 ETF（最多 3 只，按动量降序）
    public let picks: [Pick]
    /// 是否为周末收盘的正式调仓信号（非周五收盘的信号仅作参考）
    public let isWeeklyClose: Bool

    public init(date: String, gateOn: Bool, shClose: Double, shMA: Double,
                shGapPct: Double, sigmaPct: Double?, equityWeight: Double,
                defenseWeight: Double, defenseClose: Double,
                picks: [Pick], isWeeklyClose: Bool) {
        self.date = date
        self.gateOn = gateOn
        self.shClose = shClose
        self.shMA = shMA
        self.shGapPct = shGapPct
        self.sigmaPct = sigmaPct
        self.equityWeight = equityWeight
        self.defenseWeight = defenseWeight
        self.defenseClose = defenseClose
        self.picks = picks
        self.isWeeklyClose = isWeeklyClose
    }

    /// 目标持仓（代码 → 权重），国债仓位 > 0 时一并列出。
    public var targetWeights: [(symbol: String, weight: Double)] {
        var out = picks.map { (symbol: $0.symbol, weight: $0.weight) }
        if defenseWeight > 0 {
            out.append((symbol: EtfRotationPool.defense.symbol, weight: defenseWeight))
        }
        return out
    }
}

/// 回测结果（页面展示用）。
public struct EtfRotationBacktest: Sendable {
    public struct Point: Sendable, Equatable {
        public let date: String
        public let nav: Double
    }

    /// 一个调仓周（信号日收盘 → 下一交易日开盘执行）的决策快照
    public struct Week: Sendable {
        public let date: String
        public let gateOn: Bool
        public let picks: [EtfRotationSignal.Pick]
        public let sigmaPct: Double?
        public let equityWeight: Double
        public let defenseWeight: Double
        /// 信号日收盘后的策略净值（该周调仓尚未执行）
        public let nav: Double
    }

    public struct YearReturn: Sendable, Equatable {
        public let year: String
        public let pct: Double
    }

    public struct Metrics: Sendable {
        public let start: String
        public let end: String
        public let cagrPct: Double
        public let volPct: Double
        public let mddPct: Double
        public let sharpe: Double
        public let turnoverPerYear: Double
        public let totalReturnPct: Double
        public let years: Double
        public let yearly: [YearReturn]
        public let gateClosedWeeks: Int
        public let totalWeeks: Int
        public let benchmarkCagrPct: Double
        public let benchmarkMddPct: Double
    }

    public let curve: [Point]
    public let weeks: [Week]
    public let metrics: Metrics
}

/// 策略计算：信号（最新一期）与回测（2018-01-02 起周频模拟）。
///
/// 与 Python 参考实现 `docs/策略调优/etf轮动/strategy_v1.py` 逐式对齐：
/// 标的对齐用沪深300ETF 的交易日历，缺失日按前收盘前向填充（上市前为 nil）；
/// 入场价用下周一开盘，单边成本记在调仓日；止损/止盈无，规则固定不改。
public enum EtfRotation {

    // MARK: - 内部对齐结构

    struct AlignedSeries {
        let symbol: String
        let open: [Double?]
        let close: [Double?]
        let amount: [Double?]
    }

    struct TargetResult {
        let weights: [String: Double]
        let gateOn: Bool
        let shClose: Double
        let shMA: Double
        let sigma: Double?
        let picks: [EtfRotationSignal.Pick]
        let defenseClose: Double
    }

    // MARK: - 最新信号

    /// 按给定日线（symbol → 升序日线）计算最新一期信号。
    ///
    /// - Parameter asOf: 截止日（含）；nil = 用基准日历的最后一天。
    /// - Returns: 数据不足（缺沪深300ETF / 国债ETF / 日历为空）时返回 nil。
    public static func computeSignal(bars: [String: [EtfRotationBar]], asOf: String? = nil,
                                     universe: [EtfRotationUniverseItem]? = nil) -> EtfRotationSignal? {
        let benchAll = (bars[EtfRotationPool.benchmark.symbol] ?? []).sorted { $0.day < $1.day }
        let bench = asOf.map { cut in benchAll.filter { $0.day <= cut } } ?? benchAll
        guard !bench.isEmpty else { return nil }
        let cal = bench.map(\.day)
        guard let defenseBars = bars[EtfRotationPool.defense.symbol], !defenseBars.isEmpty else { return nil }

        let dynamicUniverse: [EtfRotationUniverseItem]? = (universe?.isEmpty == false) ? universe : nil
        var symbols = Set(EtfRotationPool.all.map(\.symbol))
        symbols.insert(EtfRotationPool.benchmark.symbol)
        symbols.insert(EtfRotationPool.defense.symbol)
        if let dynamicUniverse { symbols.formUnion(dynamicUniverse.map(\.symbol)) }
        var aligned: [String: AlignedSeries] = [:]
        for symbol in symbols {
            aligned[symbol] = align(bars[symbol] ?? [], cal)
        }
        let i = cal.count - 1
        let date = cal[i]
        let t: TargetResult
        if let dynamicUniverse {
            t = targetDynamic(at: i, aligned: aligned, universe: dynamicUniverse, day: date)
        } else {
            t = target(at: i, aligned: aligned)
        }
        let picks = t.picks
        let equityWeight = picks.reduce(0.0) { $0 + $1.weight }
        let defenseWeight = t.weights[EtfRotationPool.defense.symbol] ?? 0
        return EtfRotationSignal(
            date: date, gateOn: t.gateOn, shClose: t.shClose, shMA: t.shMA,
            shGapPct: round2(t.shMA > 0 ? (t.shClose / t.shMA - 1) * 100 : 0),
            sigmaPct: t.sigma.map { round2($0 * 100) },
            equityWeight: equityWeight, defenseWeight: defenseWeight,
            defenseClose: t.defenseClose,
            picks: picks, isWeeklyClose: isWeeklyClose(date))
    }

    /// 判断 `day` 是否为其所在 ISO 周最后一个交易日（周五，或周内后续日期均非交易日）。
    public static func isWeeklyClose(_ day: String) -> Bool {
        guard let d = ChinaTime.parseDay(day) else { return false }
        let wd = ChinaTime.weekday(d)   // 1=周日 … 7=周六
        // 周五（6）及周末（数据不会出现，兜底按周末收盘算）→ 直接是周收盘
        if wd == 6 || wd == 7 || wd == 1 { return true }
        // 周一~周四：看同一 ISO 周剩余的工作日是否都是休市（取不到日历时保守按"还有交易日"算）
        let remaining = 6 - wd
        for offset in 1...remaining {
            guard let next = ChinaTime.shiftDays(day, offset) else { continue }
            if TradingCalendarSource.isTradingDay(next) != false { return false }
        }
        return true
    }

    // MARK: - 回测

    /// 周频回测（起点 2018-01-02；默认基金佣金万 0.8、免5）。
    ///
    /// - Returns: 数据不足（不足 2 个交易日或基准缺失）时返回 nil。
    public static func backtest(bars: [String: [EtfRotationBar]]) -> EtfRotationBacktest? {
        backtestImpl(bars: bars, universe: nil, fees: TradingFeeSettings())
    }

    /// 周频回测（显式传入费率设置）
    public static func backtest(bars: [String: [EtfRotationBar]],
                                fees: TradingFeeSettings) -> EtfRotationBacktest? {
        backtestImpl(bars: bars, universe: nil, fees: fees)
    }

    /// 动态标的池回测：每个交易日按「上市满 60 日 + 20 日均额≥5000 万 + 同指数留最流动」筛候选。
    public static func backtest(bars: [String: [EtfRotationBar]],
                                universe: [EtfRotationUniverseItem]) -> EtfRotationBacktest? {
        backtestImpl(bars: bars, universe: universe.isEmpty ? nil : universe,
                     fees: TradingFeeSettings())
    }

    /// 动态标的池回测（显式传入费率设置）
    public static func backtest(bars: [String: [EtfRotationBar]],
                                universe: [EtfRotationUniverseItem],
                                fees: TradingFeeSettings) -> EtfRotationBacktest? {
        backtestImpl(bars: bars, universe: universe.isEmpty ? nil : universe, fees: fees)
    }

    private static func backtestImpl(bars: [String: [EtfRotationBar]],
                                     universe: [EtfRotationUniverseItem]?,
                                     fees rawFees: TradingFeeSettings) -> EtfRotationBacktest? {
        let fees = rawFees.validated()
        let backtestCapital = max(1_000, fees.backtestCapital)
        let holdingDaily = fees.fundHoldingAnnualPct > 0
            ? fees.fundHoldingAnnualPct / 100 / 252 : 0
        let benchBars = (bars[EtfRotationPool.benchmark.symbol] ?? []).sorted { $0.day < $1.day }
        let cal = benchBars.map(\.day)
        guard cal.count > 1 else { return nil }
        var symbols = Set(EtfRotationPool.all.map(\.symbol))
        symbols.insert(EtfRotationPool.benchmark.symbol)
        symbols.insert(EtfRotationPool.defense.symbol)
        if let universe { symbols.formUnion(universe.map(\.symbol)) }
        var aligned: [String: AlignedSeries] = [:]
        for symbol in symbols {
            aligned[symbol] = align(bars[symbol] ?? [], cal)
        }
        guard let startIdx = cal.firstIndex(where: { $0 >= EtfRotationRule.backtestStart }),
              startIdx < cal.count - 1 else { return nil }

        // 调仓日：该日与下一交易日的 ISO 周不同（= 每周最后一个交易日），且不早于回测起点
        var rebalanceDays = Set<Int>()
        for i in 0..<(cal.count - 1) {
            if cal[i] >= EtfRotationRule.backtestStart,
               isoWeekKey(cal[i]) != isoWeekKey(cal[i + 1]) {
                rebalanceDays.insert(i)
            }
        }

        var nav = 1.0
        var weights: [String: Double] = [:]
        var pending: (execIndex: Int, target: TargetResult)?
        var curve: [EtfRotationBacktest.Point] = [.init(date: cal[startIdx], nav: 1.0)]
        var weeks: [EtfRotationBacktest.Week] = []
        var turns: [Double] = []

        for i in (startIdx + 1)..<cal.count {
            if let p = pending, p.execIndex == i {
                // 调仓日（周一开盘）：先按开盘价相对昨收漂移权重，再计换手成本
                let tgt = p.target.weights
                var drift: [String: Double] = [:]
                var sumDrift = 0.0
                for (s, wt) in weights {
                    guard let a = aligned[s], let o = a.open[i], let pc = a.close[i - 1], pc > 0 else { continue }
                    let v = wt * o / pc
                    drift[s] = v
                    sumDrift += v
                }
                let cash = max(0.0, 1.0 - weights.values.reduce(0, +))
                let tot = sumDrift + cash
                // 隔夜跳空：旧持仓按前收→今开的真实变动先计入净值，再计换手成本。
                // （之前漏乘 tot，等于把每个调仓周的隔夜涨跌都丢掉，回测净值会虚高。）
                nav *= tot
                var normDrift: [String: Double] = [:]
                if tot > 0 { for (k, v) in drift { normDrift[k] = v / tot } }
                let keys = Set(tgt.keys).union(normDrift.keys)
                var turnover2 = 0.0
                for k in keys {
                    turnover2 += abs((tgt[k] ?? 0) - (normDrift[k] ?? 0))
                }
                turnover2 += abs(cash / max(tot, .leastNonzeroMagnitude)
                                 - (1.0 - tgt.values.reduce(0, +)))
                // 佣金按每笔成交金额 × 费率、再取最低佣金（免5 时不设下限）。
                // 最低佣金是绝对金额：用回测本金折算，避免直接乘权重换手率漏掉小额账户的 1/2/5 元下限。
                if fees.fund.rateWan > 0 || fees.fund.minFee > 0 {
                    let portfolioValue = nav * backtestCapital
                    var feeYuan = 0.0
                    for k in keys {
                        let delta = abs((tgt[k] ?? 0) - (normDrift[k] ?? 0))
                        guard delta > 1e-12 else { continue }
                        feeYuan += fees.fund.fee(forAmount: delta * portfolioValue)
                    }
                    if feeYuan > 0 { nav -= feeYuan / backtestCapital }
                }
                turns.append(turnover2 / 2)
                weights = tgt
                pending = nil
                var r = 0.0
                for (s, wt) in weights {
                    guard let a = aligned[s], let o = a.open[i], let c = a.close[i], o > 0 else { continue }
                    r += wt * (c / o - 1)
                }
                nav *= (1 + r)
            } else {
                var r = 0.0
                for (s, wt) in weights {
                    guard let a = aligned[s], let c = a.close[i], let pc = a.close[i - 1], pc > 0 else { continue }
                    r += wt * (c / pc - 1)
                }
                nav *= (1 + r)
                if !weights.isEmpty {
                    var dr: [String: Double] = [:]
                    var tt = 0.0
                    for (s, wt) in weights {
                        guard let a = aligned[s], let c = a.close[i], let pc = a.close[i - 1], pc > 0 else { continue }
                        let v = wt * c / pc
                        dr[s] = v
                        tt += v
                    }
                    if tt > 0 { for (k, v) in dr { weights[k] = v / tt } }
                }
            }
            if holdingDaily > 0 && !weights.isEmpty {
                nav *= (1 - holdingDaily)
            }
            curve.append(.init(date: cal[i], nav: nav))
            if rebalanceDays.contains(i) {
                let t: TargetResult
                if let universe {
                    t = targetDynamic(at: i, aligned: aligned, universe: universe, day: cal[i])
                } else {
                    t = target(at: i, aligned: aligned)
                }
                pending = (i + 1, t)
                let eqWeight = t.picks.reduce(0.0) { $0 + $1.weight }
                let defWeight = t.weights[EtfRotationPool.defense.symbol] ?? 0
                weeks.append(.init(date: cal[i], gateOn: t.gateOn, picks: t.picks,
                                   sigmaPct: t.sigma.map { round2($0 * 100) },
                                   equityWeight: eqWeight, defenseWeight: defWeight, nav: nav))
            }
        }

        guard let metrics = metrics(curve: curve, turns: turns, weeks: weeks,
                                    aligned: aligned, cal: cal, startIdx: startIdx) else { return nil }
        return EtfRotationBacktest(curve: curve, weeks: weeks, metrics: metrics)
    }

    // MARK: - 逐式规则

    /// 某个交易日收盘的目标组合（核心规则）。
    static func target(at i: Int, aligned: [String: AlignedSeries]) -> TargetResult {
        guard let bench = aligned[EtfRotationPool.benchmark.symbol],
              i < bench.close.count, let bc = bench.close[i] else {
            return TargetResult(weights: [EtfRotationPool.defense.symbol: 1.0],
                                gateOn: false, shClose: 0, shMA: 0, sigma: nil, picks: [],
                                defenseClose: aligned[EtfRotationPool.defense.symbol]?.close[i] ?? 0)
        }
        // 闸门：MA120 必须算得出且收盘 ≥ 均线
        var ma: Double?
        if i + 1 >= EtfRotationRule.gateWindow {
            var sum = 0.0
            var ok = true
            for k in (i - EtfRotationRule.gateWindow + 1)...i {
                if let c = bench.close[k] { sum += c } else { ok = false; break }
            }
            if ok { ma = sum / Double(EtfRotationRule.gateWindow) }
        }
        let gateOn: Bool
        if let ma, bc >= ma { gateOn = true } else { gateOn = false }
        guard gateOn else {
            return TargetResult(weights: [EtfRotationPool.defense.symbol: 1.0],
                                gateOn: false, shClose: bc, shMA: ma ?? 0, sigma: nil, picks: [],
                                defenseClose: aligned[EtfRotationPool.defense.symbol]?.close[i] ?? 0)
        }

        // 动量打分：过去 60 个交易日涨幅，取前 3
        var scored: [(m: Double, symbol: String)] = []
        for item in EtfRotationPool.equity {
            guard let a = aligned[item.symbol], i >= EtfRotationRule.lookback,
                  let c = a.close[i], let c0 = a.close[i - EtfRotationRule.lookback], c0 > 0 else { continue }
            scored.append((c / c0 - 1, item.symbol))
        }
        // 与 Python `sc.sort(reverse=True)` 同序：动量降序，并列按代码降序
        scored.sort { $0.m != $1.m ? $0.m > $1.m : $0.symbol > $1.symbol }
        let sel = Array(scored.prefix(EtfRotationRule.topN))
        guard !sel.isEmpty else {
            return TargetResult(weights: [EtfRotationPool.defense.symbol: 1.0],
                                gateOn: true, shClose: bc, shMA: ma ?? 0, sigma: nil, picks: [],
                                defenseClose: aligned[EtfRotationPool.defense.symbol]?.close[i] ?? 0)
        }

        // 波动率目标：σ = 入选各只过去 20 日年化波动的均值；股票总仓位 = min(1, 20%/σ)
        var vols: [Double] = []
        var valid: [(m: Double, symbol: String)] = []
        for s in sel {
            guard let a = aligned[s.symbol], let v = vol20(a, i) else { continue }
            vols.append(v)
            valid.append(s)
        }
        guard !valid.isEmpty else {
            return TargetResult(weights: [EtfRotationPool.defense.symbol: 1.0],
                                gateOn: true, shClose: bc, shMA: ma ?? 0, sigma: nil, picks: [],
                                defenseClose: aligned[EtfRotationPool.defense.symbol]?.close[i] ?? 0)
        }
        let sigma = vols.reduce(0, +) / Double(vols.count)
        let scale = sigma > 0 ? min(1.0, EtfRotationRule.targetVol / sigma) : 1.0
        var weights: [String: Double] = [:]
        var picks: [EtfRotationSignal.Pick] = []
        for s in valid {
            let w = scale / Double(valid.count)
            weights[s.symbol] = w
            let px = aligned[s.symbol]?.close[i] ?? 0
            picks.append(.init(symbol: s.symbol, name: EtfRotationPool.name(s.symbol),
                               momentumPct: round2(s.m * 100), weight: w, close: px))
        }
        let defenseWeight = scale < 1.0 ? 1.0 - scale : 0.0
        if defenseWeight > 0 { weights[EtfRotationPool.defense.symbol] = defenseWeight }
        return TargetResult(weights: weights, gateOn: true, shClose: bc, shMA: ma ?? 0,
                            sigma: sigma, picks: picks,
                            defenseClose: aligned[EtfRotationPool.defense.symbol]?.close[i] ?? 0)
    }

    /// 动态池目标组合：闸门/动量/波动率目标与 v1.0 相同，候选先经流动性 + 同指数去重。
    static func targetDynamic(at i: Int, aligned: [String: AlignedSeries],
                              universe: [EtfRotationUniverseItem], day: String) -> TargetResult {
        guard let bench = aligned[EtfRotationPool.benchmark.symbol],
              i < bench.close.count, let bc = bench.close[i] else {
            return TargetResult(weights: [EtfRotationPool.defense.symbol: 1.0],
                                gateOn: false, shClose: 0, shMA: 0, sigma: nil, picks: [],
                                defenseClose: aligned[EtfRotationPool.defense.symbol]?.close[i] ?? 0)
        }
        var ma: Double?
        if i + 1 >= EtfRotationRule.gateWindow {
            var sum = 0.0
            var ok = true
            for k in (i - EtfRotationRule.gateWindow + 1)...i {
                if let c = bench.close[k] { sum += c } else { ok = false; break }
            }
            if ok { ma = sum / Double(EtfRotationRule.gateWindow) }
        }
        let gateOn: Bool
        if let ma, bc >= ma { gateOn = true } else { gateOn = false }
        let defenseClose = aligned[EtfRotationPool.defense.symbol]?.close[i] ?? 0
        guard gateOn else {
            return TargetResult(weights: [EtfRotationPool.defense.symbol: 1.0],
                                gateOn: false, shClose: bc, shMA: ma ?? 0, sigma: nil, picks: [],
                                defenseClose: defenseClose)
        }

        let eligible = EtfRotationUniverseRules.eligibleByIndex(
            universe: universe, aligned: aligned, at: i, day: day)
        var scored: [(m: Double, symbol: String)] = []
        for (symbol, _) in eligible {
            guard let a = aligned[symbol], i >= EtfRotationRule.lookback,
                  let c = a.close[i], let c0 = a.close[i - EtfRotationRule.lookback], c0 > 0 else { continue }
            scored.append((c / c0 - 1, symbol))
        }
        scored.sort { $0.m != $1.m ? $0.m > $1.m : $0.symbol > $1.symbol }
        let sel = Array(scored.prefix(EtfRotationRule.topN))
        guard !sel.isEmpty else {
            return TargetResult(weights: [EtfRotationPool.defense.symbol: 1.0],
                                gateOn: true, shClose: bc, shMA: ma ?? 0, sigma: nil, picks: [],
                                defenseClose: defenseClose)
        }

        var vols: [Double] = []
        var valid: [(m: Double, symbol: String)] = []
        for s in sel {
            guard let a = aligned[s.symbol], let v = vol20(a, i) else { continue }
            vols.append(v)
            valid.append(s)
        }
        guard !valid.isEmpty else {
            return TargetResult(weights: [EtfRotationPool.defense.symbol: 1.0],
                                gateOn: true, shClose: bc, shMA: ma ?? 0, sigma: nil, picks: [],
                                defenseClose: defenseClose)
        }
        let sigma = vols.reduce(0, +) / Double(vols.count)
        let scale = sigma > 0 ? min(1.0, EtfRotationRule.targetVol / sigma) : 1.0
        var names: [String: String] = [:]
        for item in universe { names[item.symbol] = item.name }
        var weights: [String: Double] = [:]
        var picks: [EtfRotationSignal.Pick] = []
        for s in valid {
            let w = scale / Double(valid.count)
            weights[s.symbol] = w
            let px = aligned[s.symbol]?.close[i] ?? 0
            picks.append(.init(symbol: s.symbol, name: names[s.symbol] ?? EtfRotationPool.name(s.symbol),
                               momentumPct: round2(s.m * 100), weight: w, close: px))
        }
        let defenseWeight = scale < 1.0 ? 1.0 - scale : 0.0
        if defenseWeight > 0 { weights[EtfRotationPool.defense.symbol] = defenseWeight }
        return TargetResult(weights: weights, gateOn: true, shClose: bc, shMA: ma ?? 0,
                            sigma: sigma, picks: picks, defenseClose: defenseClose)
    }

    /// 20 日年化波动（日收益**样本**标准差 × √252；与 Python `statistics.stdev` 同口径）
    static func vol20(_ a: AlignedSeries, _ i: Int) -> Double? {
        guard i >= EtfRotationRule.volWindow else { return nil }
        var rets: [Double] = []
        rets.reserveCapacity(EtfRotationRule.volWindow)
        for k in (i - EtfRotationRule.volWindow + 1)...i {
            guard let c = a.close[k], let p = a.close[k - 1], p > 0 else { return nil }
            rets.append(c / p - 1)
        }
        guard let sd = stdev(rets) else { return nil }
        return sd * sqrt(252.0)
    }

    /// 样本标准差（n-1；n<2 → nil）
    static func stdev(_ xs: [Double]) -> Double? {
        guard xs.count > 1 else { return nil }
        let mean = xs.reduce(0, +) / Double(xs.count)
        let ss = xs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
        return sqrt(ss / Double(xs.count - 1))
    }

    /// 对齐到基准日历：缺失日按前收盘前向填充（上市前为 nil）；成交额缺失日记 0。
    static func align(_ bars: [EtfRotationBar], _ cal: [String]) -> AlignedSeries {
        var byDay: [String: EtfRotationBar] = [:]
        byDay.reserveCapacity(bars.count)
        for b in bars { byDay[b.day] = b }
        var opens = [Double?](repeating: nil, count: cal.count)
        var closes = [Double?](repeating: nil, count: cal.count)
        var amounts = [Double?](repeating: nil, count: cal.count)
        var last: Double?
        for (i, day) in cal.enumerated() {
            if let b = byDay[day] {
                opens[i] = b.open
                closes[i] = b.close
                amounts[i] = b.amount
                last = b.close
            } else if let l = last {
                opens[i] = l
                closes[i] = l
                amounts[i] = 0.0
            }
        }
        return AlignedSeries(symbol: "", open: opens, close: closes, amount: amounts)
    }

    static func isoWeekKey(_ day: String) -> Int {
        guard let d = ChinaTime.parseDay(day) else { return 0 }
        var c = Calendar(identifier: .iso8601)
        c.timeZone = ChinaTime.zone
        let comps = c.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d)
        return (comps.yearForWeekOfYear ?? 0) * 100 + (comps.weekOfYear ?? 0)
    }

    // MARK: - 指标

    private static func metrics(curve: [EtfRotationBacktest.Point], turns: [Double],
                                weeks: [EtfRotationBacktest.Week],
                                aligned: [String: AlignedSeries], cal: [String],
                                startIdx: Int) -> EtfRotationBacktest.Metrics? {
        guard let first = curve.first, let last = curve.last else { return nil }
        let vals = curve.map(\.nav)
        let dates = curve.map(\.date)
        let months = Set(dates.map { String($0.prefix(7)) })
        let years = max(Double(months.count) / 12.0, 1e-9)
        let cagr = pow(max(vals[vals.count - 1], 1e-12), 1 / years) - 1
        var rets: [Double] = []
        if vals.count > 1 {
            for k in 1..<vals.count { rets.append(vals[k] / vals[k - 1] - 1) }
        }
        let vol = (stdev(rets) ?? 0) * sqrt(252.0)
        var peak = vals[0]
        var mdd = 0.0
        for v in vals {
            peak = max(peak, v)
            mdd = min(mdd, v / peak - 1)
        }
        let sharpe = vol > 0 ? cagr / vol : 0
        let totalReturn = (vals[vals.count - 1] / vals[0] - 1) * 100

        var yearly: [EtfRotationBacktest.YearReturn] = []
        let yearList = Array(Set(dates.map { String($0.prefix(4)) })).sorted()
        for y in yearList {
            guard let fi = dates.firstIndex(where: { $0.hasPrefix(y) }),
                  let li = dates.lastIndex(where: { $0.hasPrefix(y) }) else { continue }
            let base = fi > 0 ? vals[fi - 1] : vals[fi]
            yearly.append(.init(year: y, pct: round1((vals[li] / base - 1) * 100)))
        }

        // 基准（沪深300ETF 买入持有）
        var benchCagr = 0.0
        var benchMdd = 0.0
        if let bench = aligned[EtfRotationPool.benchmark.symbol],
           let c0 = bench.close[startIdx], c0 > 0,
           let c1 = bench.close[cal.count - 1] {
            benchCagr = pow(c1 / c0, 1 / years) - 1
            var p = c0
            var dd = 0.0
            for k in startIdx..<cal.count {
                guard let c = bench.close[k] else { continue }
                p = max(p, c)
                dd = min(dd, c / p - 1)
            }
            benchMdd = dd
        }
        let closed = weeks.filter { !$0.gateOn }.count
        return EtfRotationBacktest.Metrics(
            start: first.date, end: last.date,
            cagrPct: round1(cagr * 100), volPct: round1(vol * 100),
            mddPct: round1(mdd * 100), sharpe: round2(sharpe),
            turnoverPerYear: round1(turns.reduce(0, +) / years),
            totalReturnPct: round1(totalReturn), years: round1(years),
            yearly: yearly, gateClosedWeeks: closed, totalWeeks: weeks.count,
            benchmarkCagrPct: round1(benchCagr * 100), benchmarkMddPct: round1(benchMdd * 100))
    }

    private static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    private static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}