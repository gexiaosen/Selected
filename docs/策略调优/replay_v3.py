#!/usr/bin/env python3
"""深选 v2.0 vs v3.0 回放对比（只读，不改库）。

用法：
  python3 replay_v3.py [selected.sqlite3 路径] [候选参数.json 路径]

口径：
  · 样本 = picks 中每个 (date, code) 的末轮行（与线上"当日最终结论"一致），
    关联 stock_outcomes，跳过 skipped；
  · 过滤条件按各参数集自身的 profile_filter / hard_filter 重新回筛候选项；
  · 打分用 Screener.scoreStock 的 Python 复刻（含 lookup 表的 le/gt 取阈规则、
    tier_lock、non-int 明细截断落库的已知差异 —— 仅影响 688 科创板量比 ≥1.8 的 20 条）；
  · L3（纪律口径）= stock_outcomes.disc_profit：卖出窗口 09:30–11:30、目标 +1.5%、
    窗口内 5 分钟线最高价触及目标即成交，否则按窗口末收盘；仅 2026-09 起有值。
  · A/B 期（2026-09 前）没有 L3，只看 closeWin / hit1.5 作代理，仅供参考。
"""
import sqlite3, os, json, statistics as st, sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_DB = os.path.expanduser("~/Library/Application Support/Selected/selected.sqlite3")
DEFAULT_PARAMS = os.path.join(HERE, "深选v3.0-校准.params.json")


def _num(x, default=0.0):
    if isinstance(x, bool):
        return default
    if isinstance(x, (int, float)):
        return float(x)
    return default


def lookup(table, v):
    """复刻 lookupTableHitRaw：le/lt 取最小阈值，gt/ge 取最大阈值；同时命中取阈值较大者（相等取 le）。"""
    if v is None:
        return (0, None)
    le = None
    gt = None
    for k, raw in table.items():
        if isinstance(raw, bool):
            continue
        for pref in ("le", "lt", "ge", "gt"):
            if k.startswith(pref):
                rest = k[len(pref):]
                neg = rest.startswith("_neg")
                if neg:
                    rest = rest[4:]
                try:
                    thr = float(rest)
                except ValueError:
                    break
                if neg:
                    thr = -thr
                op = pref
                break
        else:
            continue
        hit = (v <= thr) if op == "le" else (v < thr) if op == "lt" else (v >= thr) if op == "ge" else (v > thr)
        if not hit:
            continue
        if op in ("le", "lt"):
            if le is None or thr < le[0]:
                le = (thr, raw, k)
        else:
            if gt is None or thr > gt[0]:
                gt = (thr, raw, k)
    if le and gt:
        pick = le if le[0] >= gt[0] else gt
    elif le:
        pick = le
    elif gt:
        pick = gt
    else:
        return (0, None)
    return (pick[1], pick[2])


def score_stock(row, deep, env, params):
    sc = params.get("scoring", {})
    bonus = sc.get("bonus", {})
    pen = sc.get("penalty", {})
    s = 0.0

    ma_pass = bool(deep.get("ma_pass"))
    if ma_pass:
        s += _num(bonus.get("ma_bullish"))
    else:
        dv, _ = lookup(pen.get("ma_deviation", {}), deep.get("ma_deviation"))
        s += _num(dv)

    vm = _num(deep.get("vol_mult_5d"))
    vh = bonus.get("vol_mult_high") or [None, 0]
    vmid = bonus.get("vol_mult_mid") or [None, 0]
    if vh and vh[0] is not None and vm >= _num(vh[0]):
        s += _num(vh[1] if len(vh) > 1 else 0)
    elif vmid and vmid[0] is not None and vm >= _num(vmid[0]):
        s += _num(vmid[1] if len(vmid) > 1 else 0)
    vs = pen.get("vol_shrink") or {}
    if vm < _num(vs.get("threshold", 0)):
        s += _num(vs.get("score"))

    cu = int(_num(deep.get("consec_up")))
    v, _ = lookup(bonus.get("consec_up", {}), float(cu)); s += _num(v)

    c5 = deep.get("cum_5d")
    if c5 is not None:
        v, _ = lookup(bonus.get("cum_5d", {}), c5); s += _num(v)
        low = pen.get("cum_5d_low")
        if isinstance(low, dict) and c5 < _num(low.get("threshold", 0)):
            s += _num(low.get("score"))

    v, _ = lookup(bonus.get("dist_low", {}), deep.get("dist_from_low")); s += _num(v)
    v, _ = lookup(bonus.get("dist_high", {}), deep.get("dist_from_high")); s += _num(v)

    fs = row.get("form_score")
    if fs == 3:
        s += _num(bonus.get("form_full"))
    elif fs == 2:
        s += _num(bonus.get("form_pass"))

    if bool(env.get("sh_ok")) and bool(env.get("ratio_ok")):
        s += _num(bonus.get("market_ok_ok"))
    elif bool(env.get("sh_ok")):
        s += _num(bonus.get("market_ok_only"))

    if deep.get("ma20_slope_up"):
        s += _num(bonus.get("ma20_slope_up"))

    ic = deep.get("intraday") or {}
    iccfg = sc.get("intraday") or {}
    if ic and iccfg.get("enabled", True):
        tvr = ic.get("tail_vol_ratio")
        if tvr is not None and tvr >= _num(iccfg.get("tail_vol_ratio_min", 1.5)):
            s += _num(iccfg.get("tail_vol_ratio_score", 0))
        tg = ic.get("tail_gain_pct")
        if tg is not None and tg >= _num(iccfg.get("tail_gain_min", 0.3)):
            s += _num(iccfg.get("tail_gain_score", 8))
        cp = ic.get("close_position")
        if cp is not None and cp >= _num(iccfg.get("close_position_min", 0.9)):
            s += _num(iccfg.get("close_position_score", 15))
        if ic.get("tail_new_high"):
            s += _num(iccfg.get("tail_new_high_score", 0))
        ha = ic.get("high_age_ratio")
        if ha is not None and ha >= _num(iccfg.get("high_age_max", 0.85)):
            s += _num(iccfg.get("stale_high_penalty", -8))

    v, _ = lookup(pen.get("prev_1d", {}), deep.get("prev_1d")); s += _num(v)

    vr = _num(row.get("volume_ratio"))
    stg = pen.get("stagnation") or {}
    if vr >= _num(stg.get("vol_ratio_min", 0)) and _num(deep.get("gain_ratio")) < _num(stg.get("gain_ratio", 0)):
        s += _num(stg.get("score"))
    ls = pen.get("long_shadow") or {}
    if vr >= _num(ls.get("vol_ratio_min", 0)) and _num(deep.get("shadow_body_ratio")) > _num(ls.get("shadow_body", 0)):
        s += _num(ls.get("score"))

    lock = sc.get("tier_lock") or {}
    if lock.get("enabled") and not ma_pass and s > _num(lock.get("max_score")):
        s = _num(lock.get("max_score"))
    return s


def tier_of(score, params):
    t = params.get("scoring", {}).get("tiers", {})
    if score >= _num(t.get("tier1_min")):
        return 1
    if score >= _num(t.get("tier2_min")):
        return 2
    return 3


def passes_filters(row, params):
    pf = params.get("profile_filter", {})
    ch, vr, to, amp, pr = row.get("change_pct"), row.get("volume_ratio"), row.get("turnover"), row.get("amplitude"), row.get("price")
    if ch is None or vr is None or to is None:
        return False
    lo, hi = pf.get("change_pct", [-99, 99])
    if not (lo <= ch <= hi):
        return False
    lo, hi = pf.get("volume_ratio", [-99, 99])
    if not (lo <= vr <= hi):
        return False
    lo, hi = pf.get("turnover", [-99, 99])
    if not (lo <= to <= hi):
        return False
    if amp is not None and amp > pf.get("amplitude_max", 99):
        return False
    hf = params.get("hard_filter", {})
    if amp is not None and amp > hf.get("amplitude_max", 99):
        return False
    if pr is not None and not (hf.get("price_min", 0) <= pr <= hf.get("price_max", 1e9)):
        return False
    return True


PERIODS = [
    ("A", "2025-10-01", "2026-05-01"),
    ("B", "2026-05-01", "2026-09-01"),
    ("C", "2026-09-01", "2026-11-03"),
    ("D", "2026-11-03", "2026-12-20"),
    ("C+D", "2026-09-01", "2026-12-20"),
]


def load_samples(db_path):
    conn = sqlite3.connect("file:%s?mode=ro" % db_path, uri=True)
    conn.row_factory = sqlite3.Row
    envs = {}
    for r in conn.execute("select date, slot, market_env_json from scan_rounds"):
        envs[(r["date"], r["slot"])] = json.loads(r["market_env_json"] or "{}")
    outs = {(r["sel_date"], r["code"]): dict(r) for r in conn.execute("select * from stock_outcomes")}
    last = {}
    for r in conn.execute("select * from picks order by date, code, slot"):
        last[(r["date"], r["code"])] = dict(r)
    samples = []
    for (d, code), r in sorted(last.items()):
        o = outs.get((d, code))
        if not o or o["skipped"]:
            continue
        dj = json.loads(r["deep_info_json"] or "{}")
        sd = json.loads(r["score_details_json"] or "[]")
        fs = 3 if any("形态满分" in x for x in sd) else (2 if any("形态及格" in x for x in sd) else 0)
        samples.append(dict(row=r, deep=dj, env=envs.get((d, r["slot"]), {}), out=o, form_score=fs))
    conn.close()
    return samples


def fmt(sel):
    n = len(sel)
    if n == 0:
        return "n=0"
    outs = [x[2]["out"] for x in sel]
    dd = [o["disc_profit"] for o in outs if o.get("disc_profit") is not None]
    cw = sum(1 for o in outs if (o.get("close_profit") or 0) > 0) / n * 100
    hit = sum(1 for o in outs if (o.get("high_profit") or 0) >= 1.5) / n * 100
    t = f"n={n:4d} cw={cw:3.0f}% hit={hit:3.0f}%"
    if len(dd) >= 10:
        t += f" | L3 win={sum(1 for x in dd if x > 0)/len(dd)*100:3.0f}% avg={st.mean(dd):+.2f}"
    return t


def evaluate(samples, params):
    buckets = {}
    for s in samples:
        row = dict(s["row"])
        row["form_score"] = s["form_score"]
        if not passes_filters(row, params):
            continue
        sc = score_stock(row, s["deep"], s["env"], params)
        t = tier_of(sc, params)
        d = row["date"]
        for pn, d0, d1 in PERIODS:
            if d0 <= d < d1:
                buckets.setdefault(pn, []).append((t, sc, s))
    return buckets


def report(samples, params, label):
    b = evaluate(samples, params)
    print(f"===== {label} =====")
    for pn, _, _ in PERIODS:
        arr = b.get(pn, [])
        if not arr:
            continue
        days = len(set(x[2]["row"]["date"] for x in arr))
        t1 = [x for x in arr if x[0] == 1]
        t2 = [x for x in arr if x[0] == 2]
        t12 = t1 + t2
        print(f" [{pn:3s}] {days:3d}天 | 全池 {fmt(arr)}")
        print(f"       一档 {fmt(t1)}")
        print(f"       二档 {fmt(t2)}")
        print(f"       推荐 {fmt(t12)}  ({len(t12)/days:.1f} 只/日)")


def main():
    db_path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_DB
    cand_path = sys.argv[2] if len(sys.argv) > 2 else DEFAULT_PARAMS
    conn = sqlite3.connect("file:%s?mode=ro" % db_path, uri=True)
    row = conn.execute(
        "select p.params_json from param_versions p join counters c on c.value = p.name "
        "where c.key = 'active_param_version'").fetchone()
    if row is None:
        row = conn.execute("select params_json from param_versions where name='深选v2.0-平衡'").fetchone()
    conn.close()
    base = json.loads(row[0])
    cand = json.load(open(cand_path, encoding="utf-8"))
    samples = load_samples(db_path)
    report(samples, base, f"现行 · {base.get('version_name')}")
    report(samples, cand, f"候选 · {cand.get('version_name')}  ({os.path.basename(cand_path)})")


if __name__ == "__main__":
    main()