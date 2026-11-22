#!/usr/bin/env python3
"""
Fetches 100% official KMB + LWB BBI interchange rules from:
  - https://www.kmb.hk/storage/BBI_routeF1.js
  - https://www.kmb.hk/storage/BBI_routeB1.js
Parses all 6 discount modes, validity time limits, success_cnt, interchange
locations (xchange), and remarks, and compiles:
  1. assets/kmb_bbi_rules.bin (compact gzipped binary for Flutter runtime)
  2. Standardized AI schema summary stats
"""

import gzip
import json
import os
import re
import urllib.request

ENDPOINTS = {
    "F": "https://www.kmb.hk/storage/BBI_routeF1.js",
    "B": "https://www.kmb.hk/storage/BBI_routeB1.js",
}

VALIDITY_MAP = {
    "^": 30,
    "#": 60,
    "*": 90,
    "@": 120,
    "": 150,
}

# Compact integer mode codes matching Dart BbiDiscountMode enum order:
# 0: FIXED_DISCOUNT, 1: FREE_LEG2, 2: COMBINED_FARE_CAP,
# 3: PAY_HIGHER_LEG, 4: FIXED_LEG2_FARE, 5: REBATE
MODE_CODE = {
    "FIXED_DISCOUNT": 0,
    "FREE_LEG2": 1,
    "COMBINED_FARE_CAP": 2,
    "PAY_HIGHER_LEG": 3,
    "FIXED_LEG2_FARE": 4,
    "REBATE": 5,
}


def fetch_kmb_json(url: str) -> dict:
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        raw = resp.read().decode("utf-8-sig").strip()
    start = raw.find("{")
    end = raw.rfind("}")
    return json.loads(raw[start : end + 1])


def parse_discount(raw_text: str):
    text = raw_text.strip()
    if "免費" in text and "較平" not in text:
        return ("FREE_LEG2", 0.0)
    if "較平" in text or "搭兩程俾一程" in text:
        return ("PAY_HIGHER_LEG", 0.0)

    patterns = [
        ("FIXED_DISCOUNT", r"減\s*\$([0-9]+(?:\.[0-9]+)?)"),
        ("COMBINED_FARE_CAP", r"兩程合共\s*\$([0-9]+(?:\.[0-9]+)?)"),
        ("FIXED_LEG2_FARE", r"付\s*\$([0-9]+(?:\.[0-9]+)?)"),
        ("REBATE", r"回贈\s*\$([0-9]+(?:\.[0-9]+)?)"),
    ]
    for mode, pattern in patterns:
        m = re.search(pattern, text)
        if m:
            return (mode, float(m.group(1)))
    return (None, 0.0)


def parse_time_limit(validity_raw: str) -> int:
    v = validity_raw.strip()
    if v in VALIDITY_MAP:
        return VALIDITY_MAP[v]
    m = re.search(r"(\d+)", v)
    return int(m.group(1)) if m else 150


def clean_xchange(raw_xchange: str) -> str:
    xc = raw_xchange.strip()
    if not xc or "任何能接駁" in xc:
        return ""  # Empty string = ANY connecting stop
    # Strip KMB stop code suffix like "(TM754)" or "(YT568)"
    xc = re.sub(r"\s*\([A-Z]{2}\d+\)\s*", "", xc).strip()
    return xc


def clean_remark(rec: dict) -> str:
    # Note: KMB's `detail` HTML tooltip contains a single hardcoded placeholder string
    # ("轉乘優惠只適用於第一程於荃灣或以後登車之乘客") stamped across 15,318 unrelated routes
    # (including 258D, 259D, 74X, 19, 1A, etc.). Only `spec_remark_chi` holds real conditions.
    spec = str(rec.get("spec_remark_chi", "") or "").strip()
    if spec and spec != "--":
        return spec
    return ""


def norm_dest(s: str) -> str:
    return re.sub(r"[\s\(\)（）\-－/／]", "", s or "").strip()


def build_compact_bbi_asset():
    # String tables to keep gzipped bundle ultra-compact (~180KB for 106k rules!)
    xchange_pool = {"": 0}
    xchange_list = [""]
    remark_pool = {"": 0}
    remark_list = [""]
    dest_pool = {"": 0}
    dest_list = [""]

    def intern(val: str, pool: dict, lst: list) -> int:
        idx = pool.get(val)
        if idx is None:
            idx = len(lst)
            pool[val] = idx
            lst.append(val)
        return idx

    # Structure: rules[leg1_route] = list of [leg1DestIdx, leg2Route, leg2DestIdx, modeCode, amount, timeLimit, maxCnt, xchangeIdx, remarkIdx]
    by_leg1 = {}
    total = 0
    skipped = 0
    mode_counts = {}

    for bound, url in ENDPOINTS.items():
        data = fetch_kmb_json(url)
        for leg1_route, payload in data.items():
            if not isinstance(payload, dict):
                continue
            bus_arr = payload.get("bus_arr", [])
            leg1_dest = norm_dest(bus_arr[0].get("dest", "")) if bus_arr else ""
            leg1_dest_idx = intern(leg1_dest, dest_pool, dest_list)
            records = payload.get("Records", [])
            if not isinstance(records, list):
                continue

            bucket = by_leg1.setdefault(leg1_route, [])
            for rec in records:
                sec_route = str(rec.get("sec_routeno", "") or "").strip()
                if not sec_route or sec_route == leg1_route:
                    skipped += 1
                    continue
                disc_raw = str(rec.get("discount_max", "") or rec.get("discount", ""))
                mode, amt = parse_discount(disc_raw)
                if mode is None:
                    skipped += 1
                    continue

                sec_dest_idx = intern(norm_dest(str(rec.get("sec_dest", "") or "")), dest_pool, dest_list)
                xc_idx = intern(clean_xchange(str(rec.get("xchange", "") or "")), xchange_pool, xchange_list)
                rmk_idx = intern(clean_remark(rec), remark_pool, remark_list)
                t_lim = parse_time_limit(str(rec.get("validity", "") or ""))
                try:
                    max_cnt = int(rec.get("success_cnt", 1) or 1)
                except ValueError:
                    max_cnt = 1

                bucket.append([
                    leg1_dest_idx,
                    sec_route,
                    sec_dest_idx,
                    MODE_CODE[mode],
                    amt,
                    t_lim,
                    max_cnt,
                    xc_idx,
                    rmk_idx,
                ])
                total += 1
                mode_counts[mode] = mode_counts.get(mode, 0) + 1

    out_obj = {
        "v": 2,
        "dests": dest_list,
        "xchanges": xchange_list,
        "remarks": remark_list,
        "rules": by_leg1,
    }

    os.makedirs("assets", exist_ok=True)
    out_path = "assets/kmb_bbi_rules.bin"
    raw_bytes = json.dumps(out_obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    gz_bytes = gzip.compress(raw_bytes, compresslevel=9)
    with open(out_path, "wb") as f:
        f.write(gz_bytes)

    print(f"Compiled {total} official KMB/LWB BBI rules across {len(by_leg1)} routes (skipped {skipped})")
    print(f"Modes: {mode_counts}")
    print(f"Unique dests={len(dest_list)}, xchanges={len(xchange_list)}, remarks={len(remark_list)}")
    print(f"Asset size: {len(gz_bytes)/1024:.1f} KB (raw {len(raw_bytes)/1024:.1f} KB) -> {out_path}")


if __name__ == "__main__":
    build_compact_bbi_asset()
