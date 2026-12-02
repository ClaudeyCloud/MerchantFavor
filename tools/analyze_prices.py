# -*- coding: utf-8 -*-
"""独立验算：读取 MerchantFavor 的 SavedVariables 价格 + Data.lua，离线重算排行与方案。

用途：与插件内 Engine 的结果交叉验证，排查扫描价格是否合理。

用法：
  python tools/analyze_prices.py [--level 28] [--target 300] [--sv <path>]
"""
import argparse
import glob
import os
import sys

from lupa.lua51 import LuaRuntime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WTF = r"E:\World of Warcraft\_forever_\WTF\Account"


def find_sv():
    hits = glob.glob(os.path.join(WTF, "*", "SavedVariables", "MerchantFavor.lua"))
    if not hits:
        return None
    return max(hits, key=os.path.getmtime)


def load_data(lua):
    addon = lua.table()
    code = open(os.path.join(ROOT, "Data.lua"), encoding="utf-8").read()
    fn = lua.eval("loadstring")(code, "Data.lua")
    fn("MerchantFavor", addon)
    return addon.Data


def load_prices(lua, path):
    code = open(path, encoding="utf-8").read()
    lua.execute(code)
    db = lua.globals().MerchantFavorDB
    prices = {}
    for k, v in db["prices"].items():
        prices[int(k)] = {
            "unit": float(v["unit"]),
            "qty": int(v["qty"] or 0),
            "ts": int(v["ts"] or 0),
            "src": str(v["src"] or ""),
        }
    return prices, db


def g(c):
    return c / 10000.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--level", type=int, default=28)
    ap.add_argument("--target", type=int, default=300)
    ap.add_argument("--sv", default=None)
    args = ap.parse_args()

    sv = args.sv or find_sv()
    if not sv:
        print("找不到 MerchantFavor.lua SavedVariables")
        return 1
    print("SavedVariables:", sv)

    lua = LuaRuntime(unpack_returned_tuples=True)
    data = load_data(lua)
    prices, db = load_prices(lua, sv)

    crates, materials = data["crates"], data["materials"]
    print("价格条目: %d（扫描时间 %s）" % (len(prices), db["lastScan"]))
    n_crates = sum(1 for _ in crates.items())
    print("角色等级: %d，箱子总数: %d" % (args.level, n_crates))

    rows = []
    for cid, crate in crates.items():
        cid = int(cid)
        req = int(crate["req"] or 0)
        if req > args.level:
            continue
        favor = int(crate["favor"])
        cprice = prices.get(cid)
        if not cprice:
            continue
        best = None
        for option in crate["options"].values():
            qty, mat = int(option[1]), int(option[2])
            mp = prices.get(mat)
            if not mp:
                continue
            cost = qty * mp["unit"]
            total = cost + cprice["unit"]
            if best is None or total < best["total"]:
                m = materials[mat]
                best = {
                    "mat": mat, "matName": m["name"], "qty": qty,
                    "matUnit": mp["unit"], "matCost": cost,
                    "total": total, "gpf": total / favor,
                }
        if best:
            rows.append({
                "cid": cid, "name": crate["name"], "favor": favor,
                "crateUnit": cprice["unit"], "crateQty": cprice["qty"],
                **best,
            })

    rows.sort(key=lambda r: r["gpf"])
    print("\n=== 每点青睐成本排行（Lv%d 可用）===" % args.level)
    print("%-28s %5s %10s %11s %8s %9s" % ("箱子", "青睐", "箱价", "最佳材料", "总成本", "金币/青睐"))
    for r in rows[:15]:
        print("%-28s %5d %10s %11s %8s %9s" % (
            r["name"].replace("遭劫的板条箱：", ""),
            r["favor"],
            "%.2fg" % g(r["crateUnit"]),
            "%dx%s@%.2f" % (r["qty"], r["matName"], g(r["matUnit"])),
            "%.2fg" % g(r["total"]),
            "%.1f银" % (r["gpf"] / 100),
        ))

    # 贪心方案（同插件 Engine 逻辑）
    target = args.target
    entries, total_cost, total_favor, used = [], 0, 0, {}
    for r in rows:
        if total_favor >= target:
            break
        need = -(-(target - total_favor) // r["favor"])  # ceil
        avail = r["crateQty"] if r["crateQty"] > 0 else need
        count = min(need, avail)
        if count <= 0:
            continue
        entries.append((r, count))
        total_cost += count * r["total"]
        total_favor += count * r["favor"]
        used[r["cid"]] = count

    print("\n=== 目标 %d 青睐的贪心方案 ===" % target)
    for r, count in entries:
        print("  %s x%d  -> %d 青睐, %.2fg (%.1f银/青睐)" % (
            r["name"].replace("遭劫的板条箱：", ""), count, count * r["favor"],
            g(count * r["total"]), r["gpf"] / 100))
    print("  合计: %d 青睐, %.2fg (目标达成: %s)" % (
        total_favor, g(total_cost), total_favor >= target))

    # 材料汇总
    mats = {}
    for r, count in entries:
        mats[r["mat"]] = mats.get(r["mat"], 0) + r["qty"] * count
    print("  材料: " + ", ".join("%s x%d" % (materials[m]["name"], q) for m, q in mats.items()))

    # 价格合理性抽查：某些材料单价是否明显异常（>5g 或 <1c）
    odd = [(mid, p) for mid, p in prices.items() if p["unit"] > 50000 or p["unit"] < 1]
    if odd:
        print("\n=== 异常价格（>5g 或 <1c）===")
        for mid, p in odd:
            m = materials.get(mid)
            print("  %s %s: %.2fg qty=%d" % (mid, m["name"] if m else "?", g(p["unit"]), p["qty"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
