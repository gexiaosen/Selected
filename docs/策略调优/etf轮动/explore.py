#!/usr/bin/env python3
"""探索不同结构（择时/双动量/行业轮动/波动率目标）的回测对比。只读本地 data/。"""
import json, os, glob, math, statistics as st, datetime
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data")
END = "2026-12-17"
NON_EQUITY = {"sh518880", "sh513100", "sh513500", "sh513050", "sz159920", "sh511010"}
DEFENSIVE = "sh511010"   # 国债ETF，作为空仓替身（也有价格波动）
GOLD = "sh518880"


def load():
    raw = {}
    for p in glob.glob(os.path.join(DATA, "*.json")):
        d = json.load(open(p, encoding="utf-8"))
        bars = [b for b in d["bars"] if b[0] <= END]
        raw[d["symbol"]] = {"name": d["name"], "bars": bars, "idx": {b[0]: i for i, b in enumerate(bars)}}
    cal = [b[0] for b in raw["sh510300"]["bars"]]
    n = len(cal); series = {}
    for sym, d in raw.items():
        o = [None]*n; c = [None]*n; amt = [None]*n
        last = None
        for i, day in enumerate(cal):
            j = d["idx"].get(day)
            if j is not None:
                b = d["bars"][j]; o[i], c[i], amt[i] = b[1], b[2], b[6]; last = b[2]
            elif last is not None:
                o[i] = last; c[i] = last; amt[i] = 0.0
        series[sym] = {"name": d["name"], "open": o, "close": c, "amount": amt}
    return series, cal


def week_key(d):
    y, w, _ = datetime.date.fromisoformat(d).isocalendar()
    return (y, w)


def reb_days(cal, freq):
    out = []
    for i in range(len(cal) - 1):
        if freq == "weekly" and week_key(cal[i]) != week_key(cal[i + 1]):
            out.append(i)
        elif freq == "monthly" and cal[i][:7] != cal[i + 1][:7]:
            out.append(i)
    if freq == "biweekly":
        out = reb_days(cal, "weekly")[::2]
    return out


def simulate(series, cal, target_fn, freq="weekly", cost=0.0005, start="2018-01-02"):
    """target_fn(i) -> dict{symbol: weight}（权重和 ≤1，剩余现金按 0 收益），在 i 收盘定，i+1 开盘执行。"""
    n = len(cal)
    start_i = next(i for i, d in enumerate(cal) if d >= start)
    reb = {i for i in reb_days(cal, freq) if cal[i] >= start}
    V = 1.0; w = {}; pend = None
    curve = [(cal[start_i], 1.0)]; turns = []
    for i in range(start_i + 1, n):
        if pend and pend[0] == i:
            tgt = pend[1]; drift = {}
            for s, wt in w.items():
                drift[s] = wt * series[s]["open"][i] / series[s]["close"][i - 1]
            cash = max(0.0, 1.0 - sum(w.values()))
            tot = sum(drift.values()) + cash
            drift = {k: v / tot for k, v in drift.items()}
            t2 = sum(abs(tgt.get(k, 0.0) - drift.get(k, 0.0)) for k in set(tgt) | set(drift)) \
                 + abs(cash / tot - (1 - sum(tgt.values())))
            # 隔夜跳空：旧持仓前收→今开的收益必须计入净值，再计换手成本
            V *= tot
            V *= (1 - t2 * cost); turns.append(t2 / 2); w = dict(tgt); pend = None
            r = sum(wt * (series[s]["close"][i] / series[s]["open"][i] - 1.0) for s, wt in w.items())
            V *= (1 + r)
        else:
            r = sum(wt * (series[s]["close"][i] / series[s]["close"][i - 1] - 1.0) for s, wt in w.items())
            V *= (1 + r)
            if w:
                dr = {s: wt * series[s]["close"][i] / series[s]["close"][i - 1] for s, wt in w.items()}
                tt = sum(dr.values())
                if tt > 0: w = {k: v / tt for k, v in dr.items()}
        curve.append((cal[i], V))
        if i in reb:
            pend = (i + 1, target_fn(i))
    return curve, turns


def met(curve):
    vals = [v for _, v in curve]; dates = [d for d, _ in curve]
    years = len(set(d[:7] for d in dates)) / 12
    cagr = vals[-1] ** (1 / years) - 1
    rets = [vals[i] / vals[i - 1] - 1 for i in range(1, len(vals))]
    vol = st.stdev(rets) * math.sqrt(252)
    peak = vals[0]; mdd = 0
    for v in vals:
        peak = max(peak, v); mdd = min(mdd, v / peak - 1)
    return cagr, vol, mdd, (cagr / vol if vol else 0), years


def show(name, curve, turns=None, n_param=None):
    c, v, dd, sh, yr = met(curve)
    extra = f" 换手/年 {sum(turns)/yr:.1f}" if turns is not None else ""
    print(f"{name:46s} 年化 {c*100:5.1f}% 波动 {v*100:4.1f}% 回撤 {dd*100:6.1f}% 夏普 {sh:5.2f}{extra}")


def main():
    series, cal = load()
    n = len(cal)
    equity = sorted([s for s in series if s not in NON_EQUITY])
    broad = ["sh510300", "sh510500", "sh510050", "sz159915", "sh588000", "sh512100", "sh510880", "sz159949", "sz159901"]
    cross = ["sh510300", "sh510500", "sz159915", "sh513100", "sh518880", "sh511010"]
    # 预计算
    def mom(s, i, lb):
        c = series[s]["close"]
        if i < lb or c[i] is None or c[i - lb] is None: return None
        return c[i] / c[i - lb] - 1
    def ma(s, i, w):
        c = series[s]["close"]
        if i + 1 < w or any(x is None for x in c[i - w + 1:i + 1]): return None
        return sum(c[i - w + 1:i + 1]) / w

    print("=== 基准 ===")
    bi = next(i for i, d in enumerate(cal) if d >= "2018-01-02")
    for sym, nm in [("sh510300", "沪深300ETF 买入持有"), ("sh511010", "国债ETF 买入持有"), ("sh518880", "黄金ETF 买入持有")]:
        cv = [(cal[i], series[sym]["close"][i] / series[sym]["close"][bi]) for i in range(bi, n)]
        show(nm, cv)
    # 50/50 沪深300+国债 月度再平衡
    def tgt_5050(i): return {"sh510300": 0.5, "sh511010": 0.5}
    cv, _ = simulate(series, cal, tgt_5050, freq="monthly", cost=0.0005)
    show("50%沪深300+50%国债 月度再平衡", cv)
    # 等权 39 只股票ETF 月度再平衡
    def tgt_eq(i):
        elig = [s for s in equity if i >= 120 and series[s]["close"][i] is not None]
        return {s: 1.0 / len(elig) for s in elig}
    cv, _ = simulate(series, cal, tgt_eq, freq="monthly", cost=0.0005)
    show("等权39只股票ETF 月度再平衡", cv)

    print("\n=== A. 沪深300 趋势择时（MA200，下方持国债） ===")
    for w in (60, 120, 200):
        def tgt(i, w=w):
            ok = ma("sh510300", i, w)
            return {"sh510300": 1.0} if (ok and series["sh510300"]["close"][i] > ok) else {DEFENSIVE: 1.0}
        cv, t = simulate(series, cal, tgt, freq="weekly", cost=0.0005)
        show(f"300ETF > MA{w} 持有，否则国债（周频）", cv, t)

    print("\n=== B. 双动量：跨资产 top1/top2，绝对动量>0 否则国债 ===")
    for lb in (60, 120):
        for topn in (1, 2):
            for freq in ("weekly", "monthly"):
                def tgt(i, lb=lb, topn=topn):
                    sc = []
                    for s in cross:
                        m = mom(s, i, lb)
                        if m is None: continue
                        above = ma(s, i, 200)
                        if above is None: continue
                        m_ok = m > 0 or (s == DEFENSIVE)
                        if m > 0 and series[s]["close"][i] > above:
                            sc.append((m, s))
                    sc.sort(reverse=True)
                    sel = sc[:topn]
                    return {s: 1.0 / topn for _, s in sel} if sel else {DEFENSIVE: 1.0}
                cv, t = simulate(series, cal, tgt, freq=freq, cost=0.0005)
                show(f"双动量 LB{lb} top{topn} {freq}", cv, t)

    print("\n=== C. 行业动量 + 大盘闸门（沪深300<MA200 时空仓/国债）===")
    for lb in (20, 60, 120):
        for topn in (2, 3):
            for gate in (0, 120, 200):
                def tgt(i, lb=lb, topn=topn, gate=gate):
                    if gate:
                        m = ma("sh510300", i, gate)
                        if m is None or series["sh510300"]["close"][i] < m:
                            return {DEFENSIVE: 1.0}
                    sc = []
                    for s in equity:
                        mm = mom(s, i, lb); a = ma(s, i, 120)
                        if mm is None or a is None: continue
                        if series[s]["close"][i] > a:
                            sc.append((mm, s))
                    sc.sort(reverse=True)
                    sel = sc[:topn]
                    return {s: 1.0 / topn for _, s in sel} if sel else {DEFENSIVE: 1.0}
                cv, t = simulate(series, cal, tgt, freq="weekly", cost=0.0005)
                if gate == 0 and topn == 2: continue
                show(f"行业轮动 LB{lb} top{topn} 闸门MA{gate}", cv, t)

    print("\n=== D. 宽基+红利 轮动 top2 LB60/MA200 ===")
    for topn in (1, 2):
        def tgt(i, topn=topn):
            sc = []
            for s in broad:
                mm = mom(s, i, 60); a = ma(s, i, 200)
                if mm is None or a is None: continue
                if series[s]["close"][i] > a: sc.append((mm, s))
            sc.sort(reverse=True); sel = sc[:topn]
            return {s: 1.0 / topn for _, s in sel} if sel else {DEFENSIVE: 1.0}
        cv, t = simulate(series, cal, tgt, freq="weekly", cost=0.0005)
        show(f"宽基轮动 top{topn} LB60 MA200", cv, t)


if __name__ == "__main__":
    main()