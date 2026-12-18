#!/usr/bin/env python3
"""对候选主配置做稳健性检验：分年、分段、参数邻域、消融、波动率目标。"""
import json, os, math, statistics as st, datetime
from explore import load, simulate, met, reb_days

END = "2026-12-17"


def main():
    series, cal = load()
    n = len(cal)
    equity = sorted([s for s in series if s not in ("sh518880", "sh513100", "sh513500", "sh513050", "sz159920", "sh511010")])

    def mom(s, i, lb):
        c = series[s]["close"]
        if i < lb or c[i] is None or c[i - lb] is None: return None
        return c[i] / c[i - lb] - 1

    def ma(s, i, w):
        c = series[s]["close"]
        if i + 1 < w or any(x is None for x in c[i - w + 1:i + 1]): return None
        return sum(c[i - w + 1:i + 1]) / w

    def make_tgt(lb=60, topn=2, gate=120, etf_ma=120, defense="sh511010", vol_target=0.0):
        def tgt(i):
            # 组合波动目标：按等权 topN 的过去 20 日收益波动缩放（简单实现：用入选标的平均 vol 估计）
            if gate:
                gm = ma("sh510300", i, gate)
                if gm is None or series["sh510300"]["close"][i] < gm:
                    return {defense: 1.0}
            sc = []
            for s in equity:
                mm = mom(s, i, lb); a = ma(s, i, etf_ma)
                if mm is None or a is None: continue
                if series[s]["close"][i] > a:
                    sc.append((mm, s))
            sc.sort(reverse=True)
            sel = [s for _, s in sc[:topn]]
            if not sel:
                return {defense: 1.0}
            w = 1.0 / len(sel)
            if vol_target>0:
                # 用入选ETF过去20日收益年化波动
                vols=[]
                for s in sel:
                    c=series[s]["close"]
                    rs=[c[k]/c[k-1]-1 for k in range(i-19,i+1)]
                    vols.append(st.stdev(rs)*math.sqrt(252))
                pv=st.mean(vols)
                scale=min(1.0, vol_target/pv) if pv>0 else 1.0
                return {s: w*scale for s in sel} | ({defense: 1.0-scale} if scale<1 else {})
            return {s: w for s in sel}
        return tgt

    def curve_line(curve):
        vals=[v for _,v in curve]; ds=[d for d,_ in curve]
        out={}
        for y in sorted(set(d[:4] for d in ds)):
            idx=[i for i,d in enumerate(ds) if d[:4]==y]
            base=vals[idx[0]-1] if idx[0]>0 else vals[idx[0]]
            out[y]=vals[idx[-1]]/base-1
        return out

    def yearly_str(cv):
        return " ".join(f"{y}:{v*100:+.0f}%" for y,v in curve_line(cv).items())

    # 1) 主配置
    main_tgt = make_tgt(lb=60, topn=2, gate=120, etf_ma=120)
    cv, t = simulate(series, cal, main_tgt, freq="weekly", cost=0.0005)
    c,v,dd,sh,yr=met(cv)
    print(f"[主配置] 行业ETF轮动 LB60 top2 双重MA120 周频 成本0.05%: 年化 {c*100:.1f}% 波动 {v*100:.1f}% 最大回撤 {dd*100:.1f}% 夏普 {sh:.2f} 换手/年 {sum(t)/yr:.1f}")
    print("  年度:", yearly_str(cv))

    # 2) 分段
    print("\n分段:")
    for name,a,b in [("2018-2019","2018-01-01","2020-01-01"),("2020-2021","2020-01-01","2022-01-01"),
                     ("2022-2023","2022-01-01","2024-01-01"),("2024-2025","2024-01-01","2026-01-01"),("2026","2026-01-01","2027-01-01")]:
        seg=[(d,x) for d,x in cv if a<=d<b]
        v0=seg[0][1]; segn=[(d,x/v0) for d,x in seg]
        cc,vv,ddd,ss,_=met(segn)
        print(f"  {name}: 年化 {cc*100:5.1f}% 回撤 {ddd*100:5.1f}% 夏普 {ss:.2f}")

    # 3) 参数邻域
    print("\n参数邻域（周频 成本0.05%）  lb topn gate etfma | 年化 波动 回撤 夏普")
    for lb in (40,60,90,120):
        for topn in (2,3):
            for gate in (60,120,200):
                for em in (120,):
                    tg=make_tgt(lb=lb, topn=topn, gate=gate, etf_ma=em)
                    c2,_,_,_=None,None,None,None
                    cvs,_=simulate(series,cal,tg,freq="weekly",cost=0.0005)
                    cc,vv,ddd,ss,_=met(cvs)
                    print(f"  LB{lb:3d} top{topn} gate{gate:3d} ma{em} | {cc*100:5.1f}% {vv*100:4.1f}% {ddd*100:6.1f}% {ss:5.2f}")

    print("\nETF自身均线过滤 & 大盘闸门 消融矩阵（LB60 top2 周频）:")
    for gate in (0,120,200):
        for em in (0,60,120,200):
            tg=make_tgt(lb=60, topn=2, gate=gate, etf_ma=em if em else 1)
            cvs,_=simulate(series,cal,tg,freq="weekly",cost=0.0005)
            cc,vv,ddd,ss,_=met(cvs)
            print(f"  gate{gate:3d} etfMA{em:3d}: 年化 {cc*100:5.1f}% 回撤 {ddd*100:6.1f}% 夏普 {ss:5.2f}")

    print("\n调仓频率 & 成本（主配置）:")
    for fq in ("weekly","biweekly","monthly"):
        cvs,t=simulate(series,cal,main_tgt,freq=fq,cost=0.0005)
        cc,vv,ddd,ss,yy=met(cvs)
        print(f"  {fq:8s}: 年化 {cc*100:5.1f}% 回撤 {ddd*100:6.1f}% 夏普 {ss:5.2f} 换手/年 {sum(t)/yy:.1f}")
    for cost in (0.0,0.0005,0.001,0.002):
        cvs,t=simulate(series,cal,main_tgt,freq="weekly",cost=cost)
        cc,vv,ddd,ss,yy=met(cvs)
        print(f"  成本{cost*100:.1f}%: 年化 {cc*100:5.1f}% 回撤 {ddd*100:6.1f}% 夏普 {ss:5.2f}")

    print("\n波动率目标覆盖（主配置，按 top2 平均20日波动缩放）:")
    for vt in (0.0, 0.15, 0.20, 0.25):
        tg=make_tgt(lb=60, topn=2, gate=120, etf_ma=120, vol_target=vt)
        cvs,t=simulate(series,cal,tg,freq="weekly",cost=0.0005)
        cc,vv,ddd,ss,_=met(cvs)
        print(f"  vol_target {vt*100:.0f}%: 年化 {cc*100:5.1f}% 波动 {vv*100:4.1f}% 回撤 {ddd*100:6.1f}% 夏普 {ss:5.2f}")

    # 4) 持仓分布 top 20 出现次数
    from collections import Counter
    cnt=Counter()
    # 重新模拟记录持仓
    reb=set(i for i in reb_days(cal,"weekly") if cal[i]>="2018-01-02")
    tg=make_tgt(lb=60,topn=2,gate=120,etf_ma=120)
    for i in sorted(reb):
        tgw=tg(i)
        for s in tgw: cnt[series[s]["name"]]+=1
    print("\n主配置持仓频次 top12:", ", ".join(f"{k}:{v}" for k,v in cnt.most_common(12)))
    # 平均持仓数与空仓天数
    print("调仓日总数", len(reb))


if __name__ == "__main__":
    main()