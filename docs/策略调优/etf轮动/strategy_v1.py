#!/usr/bin/env python3
"""「周频 ETF 动量轮动 v1.0」——主策略回测 + 最新一期信号。

规则（全部见 方案.md）：
  · 股票 ETF 池：39 只（宽基 9 + 行业/主题 30），防守资产 511010 国债ETF；
  · 每周最后一个交易日收盘算信号，下一交易日开盘执行；
  · 市场闸门：沪深300ETF(510300) 收盘 > 其 120 日均线，否则全仓国债ETF；
  · 动量：过去 60 个交易日涨幅，取前 3 名等权；
  · 波动率目标：σ = 入选 3 只各自过去 20 日年化波动均值；
    股票总仓位 = min(1, 20% / σ)，余下仓位给国债ETF；
  · 单边成本 0.008%（万0.8，免5；ETF 无印花税，未含滑点）；现金部分按 0 收益。
"""
import json, os, math, statistics as st, datetime
from explore import load, simulate, met, reb_days

HERE = os.path.dirname(os.path.abspath(__file__))
DEFENSE = "sh511010"
CAP = ["sh518880", "sh513100", "sh513500", "sh513050", "sz159920", "sh511010"]


def vol20(series, s, i):
    c = series[s]["close"]
    rs = [c[k] / c[k - 1] - 1 for k in range(i - 19, i + 1)]
    return st.stdev(rs) * math.sqrt(252)


def main():
    series, cal = load()
    equity = sorted([s for s in series if s not in CAP])

    def mom(s, i, lb=60):
        c = series[s]["close"]
        if i < lb or c[i] is None or c[i - lb] is None:
            return None
        return c[i] / c[i - lb] - 1.0

    def ma(s, i, w=120):
        c = series[s]["close"]
        if i + 1 < w or any(x is None for x in c[i - w + 1:i + 1]):
            return None
        return sum(c[i - w + 1:i + 1]) / w

    def target(i):
        gm = ma("sh510300", i, 120)
        if gm is None or series["sh510300"]["close"][i] < gm:
            return {DEFENSE: 1.0}, {"gate": False}
        sc = []
        for s in equity:
            m = mom(s, i)
            if m is not None:
                sc.append((m, s))
        sc.sort(reverse=True)
        sel = [s for _, s in sc[:3]]
        if not sel:
            return {DEFENSE: 1.0}, {"gate": True, "sel": []}
        vols = [vol20(series, s, i) for s in sel]
        sigma = st.mean(vols)
        scale = min(1.0, 0.20 / sigma) if sigma > 0 else 1.0
        out = {s: scale / len(sel) for s in sel}
        if scale < 1.0:
            out[DEFENSE] = 1.0 - scale
        return out, {"gate": True, "sel": sel, "sigma": sigma, "scale": scale,
                     "scores": {s: round(mom(s, i) * 100, 2) for s in sel}}

    # 回测（用闭包持有 target 的元信息，单独包一层）
    logs = {}

    def tgt(i):
        t, info = target(i)
        logs[cal[i]] = info
        return t

    cv, turns = simulate(series, cal, tgt, freq="weekly", cost=0.00008)
    cagr, vol, mdd, sharpe, years = met(cv)
    vals = [v for _, v in cv]; ds = [d for d, _ in cv]
    yearly = {}
    for y in sorted(set(d[:4] for d in ds)):
        idx = [i for i, d in enumerate(ds) if d[:4] == y]
        base = vals[idx[0] - 1] if idx[0] > 0 else vals[idx[0]]
        yearly[y] = round((vals[idx[-1]] / base - 1) * 100, 1)

    # 基准
    def bench(sym=None):
        bi = next(i for i, d in enumerate(cal) if d >= "2018-01-02")
        return [(cal[i], series[sym]["close"][i] / series[sym]["close"][bi]) for i in range(bi, len(cal))] if sym else None

    b300 = met(bench("sh510300"))
    print("=== 回测 2018-01-02 → %s（单边成本 万0.8）===" % cal[-1])
    print(f"策略: 年化 {cagr*100:.1f}%  波动 {vol*100:.1f}%  最大回撤 {mdd*100:.1f}%  夏普 {sharpe:.2f}  换手/年 {sum(turns)/years:.1f}")
    print("年度: " + "  ".join(f"{y}:{v:+.1f}%" for y, v in yearly.items()))
    print(f"基准 沪深300ETF: 年化 {b300[0]*100:.1f}%  最大回撤 {b300[2]*100:.1f}%")

    # 闸门关闭比例
    closed = sum(1 for v in logs.values() if not v.get("gate", True))
    print(f"调仓周数 {len(logs)}，闸门关闭（持国债）{closed} 周（{closed/len(logs)*100:.0f}%）")

    # 最新一期信号
    i = len(cal) - 1
    t, info = target(i)
    print(f"\n=== 最新一期信号（{cal[i]} 收盘）===")
    print("市场闸门:", "开（可持股票ETF）" if info.get("gate") else "关（全部国债ETF）")
    if info.get("gate") and info.get("sel"):
        print("入选:", ", ".join(f"{series[s]['name']}({info['scores'][s]:+.1f}%)" for s in info["sel"]))
        print(f"估计波动 σ={info['sigma']*100:.1f}%  股票仓位 {info['scale']*100:.0f}%  国债 {100-info['scale']*100:.0f}%")
        for s in info["sel"]:
            print(f"  - {series[s]['name']} {s}: 目标权重 {t[s]*100:.1f}%")
    else:
        print("目标: 国债ETF 100%")

    # 落盘供文档引用
    out = {"period": [cv[0][0], cv[-1][0]], "cagr": round(cagr * 100, 1), "vol": round(vol * 100, 1),
           "mdd": round(mdd * 100, 1), "sharpe": round(sharpe, 2),
           "turnover_per_year": round(sum(turns) / years, 1), "yearly": yearly,
           "gate_closed_weeks": closed, "total_weeks": len(logs),
           "latest_date": cal[i], "latest": {k: (v if not isinstance(v, dict) else v) for k, v in info.items()},
           "latest_weights": {k: round(v, 3) for k, v in t.items()}}
    json.dump(out, open(os.path.join(HERE, "results_v1.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()