#!/usr/bin/env python3
"""拉取候选 ETF 日K（腾讯前复权接口），落盘为 data/<symbol>.json。

用法：python3 fetch_etf_daily.py
说明：腾讯接口单次最多 640 根，按日期向历史分段翻页；只拉 2017-01-01 至今。
"""
import json, os, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data")
BEG, END = "2017-01-01", "2026-12-18"

# 候选池：宽基 / 行业 / 防御 / 海外（均为高流动性、成立较早的 ETF）
CANDIDATES = {
    # 宽基
    "sh510300": "沪深300ETF", "sh510500": "中证500ETF", "sh510050": "上证50ETF",
    "sz159915": "创业板ETF", "sh588000": "科创50ETF", "sh512100": "中证1000ETF",
    "sh510880": "红利ETF", "sz159949": "创业板50ETF", "sz159901": "深证100ETF",
    # 行业 / 主题
    "sh512480": "半导体ETF", "sz159995": "芯片ETF", "sh512010": "医药ETF",
    "sh512170": "医疗ETF", "sh512880": "证券ETF", "sh512000": "券商ETF",
    "sh512800": "银行ETF", "sh512660": "军工ETF", "sh515030": "新能源车ETF",
    "sh515790": "光伏ETF", "sh515220": "煤炭ETF", "sh512400": "有色金属ETF",
    "sz159928": "消费ETF", "sh512690": "酒ETF", "sz159996": "家电ETF",
    "sh512980": "传媒ETF", "sh512720": "计算机ETF", "sh515050": "5G通信ETF",
    "sh512200": "房地产ETF", "sh515880": "通信ETF", "sh516160": "新能源ETF",
    "sz159869": "游戏ETF", "sh516950": "基建ETF", "sh515170": "食品饮料ETF",
    "sh512580": "环保ETF", "sh515210": "钢铁ETF", "sh515000": "科技ETF",
    "sh512760": "半导体设备ETF", "sz159611": "电力ETF", "sh512070": "证券保险ETF",
    # 防御 / 海外
    "sh518880": "黄金ETF", "sh513100": "纳指ETF", "sh513500": "标普500ETF",
    "sh513050": "中概互联网ETF", "sz159920": "恒生ETF", "sh511010": "国债ETF",
}


def fetch_one(symbol):
    bars = {}
    end = END
    for _ in range(12):
        url = ("https://proxy.finance.qq.com/ifzqgtimg/appstock/app/newfqkline/get"
               f"?param={symbol},day,{BEG},{end},640,qfq")
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
        try:
            raw = urllib.request.urlopen(req, timeout=20).read()
            d = json.loads(raw)
        except Exception as e:
            print(symbol, "err", e); break
        node = (d.get("data") or {}).get(symbol) or {}
        arr = node.get("qfqday") or node.get("day") or []
        if not arr:
            break
        for r in arr:
            # [date, open, close, high, low, volume, {}, turnover?, amount(万元)?, ...]
            try:
                bars[r[0]] = [float(r[1]), float(r[2]), float(r[3]), float(r[4]),
                              float(r[5]), float(r[8]) if len(r) > 8 and r[8] not in ("", None) else 0.0]
            except (ValueError, IndexError):
                continue
        first = arr[0][0]
        if first <= BEG or len(arr) < 640:
            break
        end = first
        time.sleep(0.15)
    out = [[d] + bars[d] for d in sorted(bars)]
    return out


def main():
    os.makedirs(DATA, exist_ok=True)
    for sym, name in CANDIDATES.items():
        path = os.path.join(DATA, f"{sym}.json")
        if os.path.exists(path):
            try:
                old = json.load(open(path, encoding="utf-8"))
                if old.get("bars") and old["bars"][-1][0] >= "2026-12-10":
                    print(sym, name, "cached", len(old["bars"])); continue
            except Exception:
                pass
        bars = fetch_one(sym)
        if not bars:
            print(sym, name, "EMPTY"); continue
        json.dump({"symbol": sym, "name": name, "bars": bars}, open(path, "w", encoding="utf-8"),
                  ensure_ascii=False)
        print(sym, name, len(bars), bars[0][0], "→", bars[-1][0], "amt(亿)", round(sum(b[6] for b in bars[-20:])/20/10000, 1))


if __name__ == "__main__":
    main()