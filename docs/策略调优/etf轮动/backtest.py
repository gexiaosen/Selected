#!/usr/bin/env python3
"""ETF 动量轮动策略回测（只读本地 data/*.json）。

规则（基准配置）：
  · 每周最后一个交易日收盘计算信号，下一交易日开盘调仓；
  · 打分 = 过去 LB 个交易日涨幅（前复权收盘价）；
  · 过滤 = 收盘价 > MA(FILTER)（FILTER=0 不过滤）；且需满足最低历史长度；
  · 取分数最高的 TOPN 只等权，其余现金（收益按 0 计）；
  · 单边成本 COST（默认 0.05%），按双边换手额计入。
"""
import json, os, glob, math, statistics as st, datetime
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data")
END_EVAL = "2026-12-17"
NON_EQUITY = {"sh518880", "sh513100", "sh513500", "sh513050", "sz159920", "sh511010"}


def load():
    raw = {}
    for p in glob.glob(os.path.join(DATA, "*.json")):
        d = json.load(open(p, encoding="utf-8"))
        bars = [b for b in d["bars"] if b[0] <= END_EVAL]
        raw[d["symbol"]] = {"name": d["name"], "bars": bars, "idx": {b[0]: i for i, b in enumerate(bars)}}
    cal = [b[0] for b in raw["sh510300"]["bars"]]
    n = len(cal)
    series = {}
    for sym, d in raw.items():
        o = [None] * n; c = [None] * n; amt = [None] * n
        last = None; lasta = None
        for i, day in enumerate(cal):
            j = d["idx"].get(day)
            if j is not None:
                b = d["bars"][j]
                o[i], c[i], amt[i] = b[1], b[2], b[6]
                last, lasta = b[2], b[6]
            elif last is not None:
                # 停牌/缺行：开收沿用前收，成交额记 0（用于流动性门槛时被排除）
                o[i] = last; c[i] = last; amt[i] = 0.0
        series[sym] = {"name": d["name"], "open": o, "close": c, "amount": amt,
                       "listed": [False if c[i] is None else True for i in range(n)]}
    return series, cal


def week_key(d):
    y, w, _ = datetime.date.fromisoformat(d).isocalendar()
    return (y, w)


def rebalance_days(cal, freq):
    days = []
    for i, d in enumerate(cal):
        if i + 1 >= len(cal):
            continue
        if freq == "weekly" and week_key(d) != week_key(cal[i + 1]):
            days.append(i)
        elif freq == "monthly" and d[:7] != cal[i + 1][:7]:
            days.append(i)
    if freq == "biweekly":
        days = rebalance_days(cal, "weekly")[::2]
    return days


def run(series, cal, universe, lookback=60, topn=3, ma_filter=200,
        freq="weekly", cost=0.0005, start="2018-01-02", liq_min=0.0):
    n = len(cal)
    reb = rebalance_days(cal, freq)
    reb_set = {i for i in reb if cal[i] >= start}
    start_i = next(i for i, d in enumerate(cal) if d >= start)

    # 预计算信号
    mom = {s: [None] * n for s in universe}
    ma_ok = {s: [False] * n for s in universe}
    for s in universe:
        c = series[s]["close"]
        for i in range(lookback, n):
            if c[i] is None or c[i - lookback] is None or c[i - lookback] <= 0:
                continue
            mom[s][i] = c[i] / c[i - lookback] - 1.0
            if ma_filter:
                if i + 1 >= ma_filter:
                    win = c[i - ma_filter + 1: i + 1]
                    if all(x is not None for x in win):
                        ma_ok[s][i] = c[i] > sum(win) / ma_filter
            else:
                ma_ok[s][i] = True
    # 流动性闸门：过去 20 日平均成交额（万元）≥ liq_min（亿）
    liq_ok = {s: [True] * n for s in universe}
    if liq_min > 0:
        for s in universe:
            a = series[s]["amount"]
            for i in range(20, n):
                win = a[i - 19: i + 1]
                liq_ok[s][i] = all(x is not None for x in win) and sum(win) / 20 >= liq_min * 10000

    V = 1.0
    w = {}
    curve = [(cal[start_i], 1.0)]
    turns = []
    pending = None
    holdings_log = {}

    for i in range(start_i + 1, n):
        if pending and pending[0] == i:
            tgt = pending[1]
            # 昨日收盘权重 → 今日开盘漂移
            drift = {}
            for s, wt in w.items():
                c0 = series[s]["close"][i - 1]; o1 = series[s]["open"][i]
                drift[s] = wt * (o1 / c0)
            cash = max(0.0, 1.0 - sum(w.values()))
            tot = sum(drift.values()) + cash
            drift = {k: v / tot for k, v in drift.items()}
            drifted_cash = cash / tot
            turn2 = sum(abs(tgt.get(k, 0.0) - drift.get(k, 0.0)) for k in set(tgt) | set(drift)) + abs(drifted_cash - (1 - sum(tgt.values())))
            # 隔夜跳空：旧持仓前收→今开的收益先计入净值，再计换手成本
            V *= tot
            V *= (1 - turn2 * cost)
            turns.append(turn2 / 2)
            w = dict(tgt)
            pending = None
            r = 0.0
            for s, wt in w.items():
                r += wt * (series[s]["close"][i] / series[s]["open"][i] - 1.0)
            V *= (1 + r)
        else:
            r = 0.0
            for s, wt in w.items():
                c0 = series[s]["close"][i - 1]; c1 = series[s]["close"][i]
                if c0 and c1 is not None:
                    r += wt * (c1 / c0 - 1.0)
            V *= (1 + r)
            if w:
                dr = {s: wt * (series[s]["close"][i] / series[s]["close"][i - 1]) for s, wt in w.items()}
                tot = sum(dr.values())
                if tot > 0:
                    w = {k: v / tot for k, v in dr.items()}
        curve.append((cal[i], V))

        if i in reb_set:
            scored = []
            for s in universe:
                if mom[s][i] is None or not ma_ok[s][i] or not liq_ok[s][i]:
                    continue
                scored.append((mom[s][i], s))
            scored.sort(reverse=True)
            sel = scored[:topn]
            tgt = {s: 1.0 / topn for _, s in sel}
            pending = (i + 1, tgt)
            holdings_log[cal[i]] = [s for _, s in sel]
    return {"curve": curve, "turnovers": turns, "holds": holdings_log}


def metrics(curve):
    vals = [v for _, v in curve]
    dates = [d for d, _ in curve]
    years = len(set(d[:7] for d in dates)) / 12.0
    cagr = vals[-1] ** (1 / max(years, 1e-6)) - 1
    rets = [vals[i] / vals[i - 1] - 1 for i in range(1, len(vals))]
    vol = st.stdev(rets) * math.sqrt(252)
    peak = vals[0]; mdd = 0.0
    for v in vals:
        peak = max(peak, v); mdd = min(mdd, v / peak - 1)
    return {"total": vals[-1] - 1, "cagr": cagr, "vol": vol, "mdd": mdd,
            "sharpe": cagr / vol if vol else 0, "calmar": cagr / abs(mdd) if mdd else 0, "years": years}


def yearly(curve):
    ds = [d for d, _ in curve]; vs = [v for _, v in curve]
    out = {}
    for y in sorted(set(d[:4] for d in ds)):
        idx = [i for i, d in enumerate(ds) if d[:4] == y]
        base = vs[idx[0] - 1] if idx[0] > 0 else vs[idx[0]]
        out[y] = vs[idx[-1]] / base - 1
    return out


def main():
    series, cal = load()
    equity = sorted([s for s in series if s not in NON_EQUITY])
    allu = sorted(series)
    print(f"股票 ETF 池 {len(equity)} 只；全池 {len(allu)} 只；日历 {cal[0]} → {cal[-1]}")

    # 基准：510300 买入持有（从 2018 起）
    bi = next(i for i, d in enumerate(cal) if d >= "2018-01-02")
    base_curve = [(cal[i], series["sh510300"]["close"][i] / series["sh510300"]["close"][bi])
                  for i in range(bi, len(cal))]
    bm = metrics(base_curve)
    print(f"\n基准 沪深300ETF: 年化 {bm['cagr']*100:.1f}% 波动 {bm['vol']*100:.1f}% 回撤 {bm['mdd']*100:.1f}% 累计 {bm['total']*100:.0f}%")
    print("  年度:", " ".join(f"{y}:{v*100:+.1f}%" for y, v in yearly(base_curve).items()))

    for label, uni in [("股票ETF池", equity), ("含黄金海外国债全池", allu)]:
        r = run(series, cal, uni, lookback=60, topn=3, ma_filter=200, freq="weekly", cost=0.0005)
        m = metrics(r["curve"])
        print(f"\n[{label}] LB60 TOP3 MA200 周频 成本0.05%: 年化 {m['cagr']*100:.1f}% 波动 {m['vol']*100:.1f}% "
              f"回撤 {m['mdd']*100:.1f}% 夏普 {m['sharpe']:.2f} 累计 {m['total']*100:.0f}% 换手/年 {sum(r['turnovers'])/m['years']:.1f}")
        print("  年度:", " ".join(f"{y}:{v*100:+.1f}%" for y, v in yearly(r["curve"]).items()))

    print("\n—— 参数敏感性（股票 ETF 池，周频，成本 0.05%）——")
    print(" lookback topN  MA |   年化   波动    回撤   夏普")
    for lb in (20, 40, 60, 120):
        for topn in (1, 2, 3, 5):
            for maf in (0, 120, 200):
                if topn == 5 and maf == 0: continue
                r = run(series, cal, equity, lookback=lb, topn=topn, ma_filter=maf, freq="weekly", cost=0.0005)
                m = metrics(r["curve"])
                print(f"{lb:>8} {topn:>4} {maf:>3} | {m['cagr']*100:>5.1f}% {m['vol']*100:>5.1f}% {m['mdd']*100:>6.1f}% {m['sharpe']:>5.2f}")

    print("\n—— 调仓频率（LB60 TOP3 MA200，成本 0.05%）——")
    for fq in ("weekly", "biweekly", "monthly"):
        r = run(series, cal, equity, lookback=60, topn=3, ma_filter=200, freq=fq, cost=0.0005)
        m = metrics(r["curve"])
        print(f"{fq:8s} 年化 {m['cagr']*100:.1f}% 回撤 {m['mdd']*100:.1f}% 夏普 {m['sharpe']:.2f} 换手/年 {sum(r['turnovers'])/m['years']:.1f}")

    print("\n—— 成本敏感性（LB60 TOP3 MA200 周频）——")
    for c in (0.0, 0.0005, 0.001, 0.002):
        r = run(series, cal, equity, lookback=60, topn=3, ma_filter=200, freq="weekly", cost=c)
        m = metrics(r["curve"])
        print(f"单边 {c*100:.2f}% 年化 {m['cagr']*100:.1f}% 回撤 {m['mdd']*100:.1f}% 夏普 {m['sharpe']:.2f}")

    print("\n—— 分段（LB60 TOP3 MA200 周频 成本0.05%）——")
    r = run(series, cal, equity, lookback=60, topn=3, ma_filter=200, freq="weekly", cost=0.0005)
    for name, a, b in [("2018-2021", "2018-01-01", "2022-01-01"), ("2022-2024", "2022-01-01", "2025-01-01"),
                       ("2025-2026", "2025-01-01", "2027-01-01")]:
        seg = [(d, v) for d, v in r["curve"] if a <= d < b]
        if len(seg) > 10:
            # 段内归一化
            v0 = seg[0][1]
            segn = [(d, v / v0) for d, v in seg]
            m = metrics(segn)
            print(f"{name}: 年化 {m['cagr']*100:.1f}% 回撤 {m['mdd']*100:.1f}% 夏普 {m['sharpe']:.2f}")


if __name__ == "__main__":
    main()