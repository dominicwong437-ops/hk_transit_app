#!/usr/bin/env python3
"""
Fetches and parses Hong Kong Bus Wiki (https://hkbus.fandom.com) BBI templates
via MediaWiki `action=parse` (which evaluates all live 2026 fare templates and #expr!).

Covers:
  - All 195 Citybus (城巴) route & hub BBI templates (HK Island, Kowloon, TKO, Sai Sha,
    North District, Tuen Mun, Airport A/E, Aberdeen Tunnel, Queen Mary Hospital, etc.)
  - All 46 Cross-Harbour (過海隧巴) templates
  - All 24 Long Win Bus (龍運) templates (Lantau Link, TMCLKL, A/E lines)
  - Major Tunnel & Cross-Operator Hub templates:
      將軍澳隧道轉車站, 將藍隧道轉車站, 海底隧道, 東區海底隧道, 西區海底隧道,
      香港仔隧道, 瑪麗醫院, 屯門赤鱲角隧道, 龍運青嶼幹線, 九巴與香港電車,
      九巴與進智公交, 城巴與港鐵, etc.

Compiles compact gzipped asset: assets/hkbus_wiki_bbi.bin
"""

import concurrent.futures
import gzip
import json
import os
import re
import urllib.parse
import urllib.request
from html.parser import HTMLParser

API_URL = "https://hkbus.fandom.com/api.php"

# Operator codes matching Dart WikiBbiOp:
# 0: ANY_BUS, 1: KMB, 2: CTB, 3: LWB, 4: TRAM, 5: GMB, 6: MTR
OP_ANY = 0
OP_KMB = 1
OP_CTB = 2
OP_LWB = 3
OP_TRAM = 4
OP_GMB = 5
OP_MTR = 6

# Mode codes matching Dart BbiDiscountMode:
# 0: fixedDiscount, 1: freeLeg2, 2: combinedFareCap,
# 3: payHigherLeg, 4: fixedLeg2Fare, 5: rebate
MODE_FIXED_DISCOUNT = 0
MODE_FREE_LEG2 = 1
MODE_COMBINED_CAP = 2
MODE_PAY_HIGHER = 3
MODE_FIXED_LEG2_FARE = 4
MODE_REBATE = 5

ROUTE_RE = re.compile(r"(?<![A-Za-z0-9])(?:NA|NB|NE|X|N|E|A|B|P|R|S|T|W|H|M|K)?\d{1,3}[A-Z]{0,2}(?![A-Za-z0-9])")


def wiki_api(params: dict) -> dict:
    params = dict(params)
    params["format"] = "json"
    url = f"{API_URL}?{urllib.parse.urlencode(params)}"
    req = urllib.request.Request(url, headers={"User-Agent": "HkTransitApp-BBI-Builder/1.0"})
    with urllib.request.urlopen(req, timeout=25) as resp:
        return json.loads(resp.read().decode("utf-8"))


class HtmlTableExtractor(HTMLParser):
    """Parses HTML tables into full 2D grids with rowspan & colspan properly expanded."""

    def __init__(self):
        super().__init__()
        self.tables = []
        self._table_stack = []
        self._in_cell = False
        self._cell_buf = []
        self._cell_attrs = {}
        self._in_sup = False

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "table":
            self._table_stack.append([])
        elif tag == "tr" and self._table_stack:
            self._table_stack[-1].append([])
        elif tag in ("td", "th") and self._table_stack and self._table_stack[-1]:
            self._in_cell = True
            self._cell_buf = []
            rs = int(a["rowspan"]) if a.get("rowspan", "").isdigit() else 1
            cs = int(a["colspan"]) if a.get("colspan", "").isdigit() else 1
            self._cell_attrs = {"rs": max(1, rs), "cs": max(1, cs), "tag": tag}
        elif tag == "br" and self._in_cell:
            self._cell_buf.append(" | ")
        elif tag == "sup" and self._in_cell:
            self._in_sup = True

    def handle_endtag(self, tag):
        if tag == "sup":
            self._in_sup = False
        elif tag in ("td", "th") and self._in_cell:
            self._in_cell = False
            txt = " ".join("".join(self._cell_buf).split())
            # Strip footnote markers like [註 1], [1], [SOU 1]
            txt = re.sub(r"\[[^\]]{1,12}\]", "", txt).strip()
            self._table_stack[-1][-1].append((txt, self._cell_attrs["rs"], self._cell_attrs["cs"]))
        elif tag == "table" and self._table_stack:
            raw_rows = self._table_stack.pop()
            if raw_rows:
                self.tables.append(self._expand_grid(raw_rows))

    def handle_data(self, data):
        if self._in_cell and not self._in_sup:
            self._cell_buf.append(data)

    @staticmethod
    def _expand_grid(raw_rows):
        grid = []
        # pending[(r, c)] = (text, orig_colspan)
        pending = {}
        for r_idx, row in enumerate(raw_rows):
            if not row:
                continue
            out_row = []
            c_idx = 0
            for text, rs, cs in row:
                while (r_idx, c_idx) in pending:
                    out_row.append(pending.pop((r_idx, c_idx)))
                    c_idx += 1
                for dr in range(rs):
                    for dc in range(cs):
                        if dr == 0 and dc == 0:
                            out_row.append((text, cs))
                        elif dr == 0:
                            out_row.append((text, cs))
                        else:
                            pending[(r_idx + dr, c_idx + dc)] = (text, cs)
                c_idx += cs
            while (r_idx, c_idx) in pending:
                out_row.append(pending.pop((r_idx, c_idx)))
                c_idx += 1
            if out_row:
                grid.append(out_row)
        return grid


def norm_dest(s: str) -> str:
    s = re.sub(r"\[[^\]]*\]", "", s or "")
    s = re.sub(r"[\s\(\)（）\-－/／、，,。:：]", "", s)
    return s.strip()


def extract_route_tokens(text: str):
    """
    Returns list of (routeNo, slashGroupId) preserving '/' slash-group identity so
    same-slash-group pairs (e.g. 962/962A/962X) are excluded when expanding colspan=2.
    """
    if not text:
        return []
    # Strip parenthetical qualifiers like (全程), (短途分段), (往機場), (只限九巴班次)
    cleaned = re.sub(r"（[^）]*）", " ", text)
    cleaned = re.sub(r"\([^)]*\)", " ", cleaned)

    if "香港電車" in text or "電車" in cleaned:
        return [("TRAM", None)]
    if "港鐵" in cleaned and not ROUTE_RE.search(cleaned):
        return [("MTR", None)]

    # Split by 、 , | newline or space, keeping ／ or / together as slash groups
    chunks = re.split(r"[、，,\|\s]+", cleaned)
    out = []
    seen = set()
    for ch in chunks:
        ch = ch.strip()
        if not ch:
            continue
        if "／" in ch or "/" in ch:
            parts = re.split(r"[／/]+", ch)
            routes_in_grp = []
            for p in parts:
                routes_in_grp.extend(ROUTE_RE.findall(p))
            grp_key = "/".join(routes_in_grp) if len(routes_in_grp) > 1 else None
            for r in routes_in_grp:
                if r not in seen:
                    seen.add(r)
                    out.append((r, grp_key))
        else:
            for r in ROUTE_RE.findall(ch):
                if r not in seen:
                    seen.add(r)
                    out.append((r, None))
    return out


def parse_time_limit(text: str, default: int = 120) -> int:
    if not text:
        return default
    m_hr = re.search(r"(\d+(?:\.\d+)?)\s*小時", text)
    if m_hr:
        return int(round(float(m_hr.group(1)) * 60))
    m_min = re.search(r"(\d+)\s*分鐘", text)
    if m_min:
        return int(m_min.group(1))
    return default


def parse_discount_cell(raw_text: str, is_leg2_fare_col: bool = False):
    """
    Parses a HK Bus Wiki discount/fare cell into (mode, amount) or None.
    Handles compound cells separated by '／' by picking the standard/first rule.
    """
    if not raw_text:
        return None
    t = raw_text.strip()
    if t in ("－", "-", "--", "—", "不適用", "沒有", "無", ""):
        return None
    # Strip parenthetical notes for cleaner matching (keep first clause if '／' splits boarding zones)
    primary = t.split("／")[0].strip() if "／" in t and ("上車" in t or "登車" in t) else t

    if "次程免費" in primary or primary == "免費" or primary.startswith("免費"):
        return (MODE_FREE_LEG2, 0.0)
    if "回贈首程" in primary or "正差額" in primary or "補差價" in primary or "補付差價" in primary or "較高" in primary:
        return (MODE_PAY_HIGHER, 0.0)

    m = re.search(r"兩程合共\s*\$?\s*([0-9]+(?:\.[0-9]+)?)", primary)
    if m:
        return (MODE_COMBINED_CAP, float(m.group(1)))

    m = re.search(r"(?:原價減|次程減|第二程減|減收|減)\s*\$?\s*([0-9]+(?:\.[0-9]+)?)", primary)
    if m:
        return (MODE_FIXED_DISCOUNT, float(m.group(1)))

    m = re.search(r"回贈\s*\$?\s*([0-9]+(?:\.[0-9]+)?)", primary)
    if m:
        return (MODE_REBATE, float(m.group(1)))

    m = re.search(r"(?:補付|補|付)\s*\$?\s*([0-9]+(?:\.[0-9]+)?)", primary)
    if m:
        return (MODE_FIXED_LEG2_FARE, float(m.group(1)))

    # MTR discount tables: "成人：$0.6" or "成人：$1.0"
    m = re.search(r"成人\s*[：:]\s*\$?\s*([0-9]+(?:\.[0-9]+)?)", primary)
    if m:
        return (MODE_FIXED_DISCOUNT, float(m.group(1)))

    # Bare dollar amount like "$3.4" or "$1.0"
    m = re.search(r"^\$?\s*([0-9]+(?:\.[0-9]+)?)$", primary.replace("（", " ").split()[0])
    if m:
        val = float(m.group(1))
        if is_leg2_fare_col:
            return (MODE_FIXED_LEG2_FARE, val)
        return (MODE_FIXED_DISCOUNT, val)

    return None


def infer_default_hub_name(title: str) -> str:
    t = title.replace("模板:", "")
    hub_keywords = [
        ("將軍澳隧道", "將軍澳隧道轉車站"),
        ("將藍隧道", "將藍隧道轉車站"),
        ("東區海底隧道", "東區海底隧道轉車站"),
        ("西區海底隧道", "西區海底隧道轉車站"),
        ("海底隧道", "海底隧道巴士轉乘站"),
        ("香港仔隧道", "香港仔隧道轉車站"),
        ("瑪麗醫院", "瑪麗醫院"),
        ("屯門赤鱲角隧道", "屯門赤鱲角隧道轉車站"),
        ("青嶼幹線", "青嶼幹線巴士轉乘站"),
        ("大老山隧道", "大老山隧道轉車站"),
        ("青沙公路", "青沙公路轉車站"),
        ("大欖隧道", "大欖隧道轉車站"),
        ("屯門公路", "屯門公路轉車站"),
        ("獅子山隧道", "獅子山隧道轉車站"),
        ("啟德隧道", "啟德隧道轉車站"),
        ("粉嶺公路", "粉嶺公路轉車站"),
        ("華明轉車站", "華明轉車站"),
        ("石門轉車站", "石門轉車站"),
    ]
    for kw, label in hub_keywords:
        if kw in t:
            return label
    return ""


def infer_template_op(title: str) -> int:
    t = title.replace("模板:", "")
    if t.startswith("城巴") or t.startswith("新巴"):
        return OP_CTB
    if t.startswith("龍運"):
        return OP_LWB
    if t.startswith("九巴"):
        return OP_KMB
    return OP_ANY


def clean_xchange(raw: str, fallback: str = "") -> str:
    s = (raw or "").strip()
    if not s or "任何" in s or "不限" in s:
        return fallback
    s = re.sub(r"\s*\|\s*", "／", s)
    return s[:48]


def parse_template_tables(title: str, html: str):
    """
    Returns list of raw rule dicts:
      (l1_op, l1_route, l1_dest, l2_op, l2_route, l2_dest, mode, amt, t_lim, xchange, dir_hint)
    """
    ext = HtmlTableExtractor()
    ext.feed(html)
    results = []
    default_hub = infer_default_hub_name(title)
    default_op = infer_template_op(title)

    # Special case: KMB <-> Hong Kong Tramways
    if "香港電車" in title:
        for grid in ext.tables:
            for row in grid:
                if len(row) < 5:
                    continue
                c0, c1, c2, c3, c4 = [x[0] for x in row[:5]]
                t_lim = parse_time_limit(row[5][0] if len(row) > 5 else "", 180)
                if "電車" in c2 and "往港島" in c1:
                    for r1, _ in extract_route_tokens(c0):
                        if r1 != "TRAM":
                            results.append((OP_KMB, r1, "", OP_TRAM, "TRAM", "", MODE_FREE_LEG2, 0.0, t_lim, "港島區各電車站", "往港島"))
                elif "電車" in c0 and ("往九龍" in c3 or "新界" in c3):
                    for r2, _ in extract_route_tokens(c2):
                        if r2 != "TRAM":
                            results.append((OP_TRAM, "TRAM", "", OP_KMB, r2, "", MODE_FIXED_DISCOUNT, 3.0, t_lim, "港島區各巴士站", "往九龍新界"))
        return results

    # Special case: KMB <-> AMS Green Minibuses (進智公交)
    if "進智公交" in title:
        for grid in ext.tables:
            for row in grid:
                if len(row) < 5:
                    continue
                c0, c1, c2, c3, c4 = [x[0] for x in row[:5]]
                disc = parse_discount_cell(c4)
                if not disc:
                    continue
                t_lim = parse_time_limit(row[5][0] if len(row) > 5 else "", 180)
                if "小巴" in c2:
                    r1s = [r for r, _ in extract_route_tokens(c0)]
                    r2s = [r for r, _ in extract_route_tokens(c2)]
                    for r1 in r1s:
                        for r2 in r2s:
                            results.append((OP_KMB, r1, "", OP_GMB, r2, "", disc[0], disc[1], t_lim, "港島區", "往港島"))
                elif "小巴" in c0:
                    r1s = [r for r, _ in extract_route_tokens(c0)]
                    r2s = [r for r, _ in extract_route_tokens(c2)]
                    for r1 in r1s:
                        for r2 in r2s:
                            results.append((OP_GMB, r1, "", OP_KMB, r2, "", disc[0], disc[1], t_lim, "港島區", "往九龍新界"))
        return results

    # Special case: Citybus <-> MTR templates (模板:城巴XX線與港鐵轉乘優惠)
    if "與港鐵轉乘優惠" in title:
        for grid in ext.tables:
            for row in grid:
                if len(row) < 4:
                    continue
                c0, c1, c2, c3 = row[0][0], row[1][0], row[2][0], row[3][0]
                t_lim = parse_time_limit(row[4][0] if len(row) > 4 else "", 90)
                disc = parse_discount_cell(c2)
                if not disc:
                    continue
                if "港鐵" in c0:
                    for r2, _ in extract_route_tokens(c1):
                        if r2 != "MTR":
                            results.append((OP_MTR, "MTR", "", OP_CTB, r2, "", disc[0], disc[1], t_lim, clean_xchange(c3), ""))
                elif "港鐵" in c1:
                    for r1, _ in extract_route_tokens(c0):
                        if r1 != "MTR":
                            results.append((OP_CTB, r1, "", OP_MTR, "MTR", "", disc[0], disc[1], t_lim, clean_xchange(c3), ""))
        return results

    # General table parser (handles Layouts 1, 2, and 3!)
    for grid in ext.tables:
        if len(grid) < 3:
            continue

        # Detect Layout 3: 2D Matrix ("第二程路線＼第一程路線" -> verified: row=leg1, col=leg2!)
        is_matrix = False
        matrix_header_row = -1
        dir_hint = ""
        for r_i, row in enumerate(grid[:4]):
            row_txt = " ".join(c[0] for c in row)
            if "北行" in row_txt:
                dir_hint = "北行"
            elif "南行" in row_txt:
                dir_hint = "南行"
            elif "東行" in row_txt:
                dir_hint = "東行"
            elif "西行" in row_txt:
                dir_hint = "西行"
            if row and ("＼" in row[0][0] or "\\" in row[0][0]):
                is_matrix = True
                matrix_header_row = r_i
                break

        if is_matrix:
            col_headers = grid[matrix_header_row]
            # Parse leg2 routes from each column header (col 1..N)
            col_routes = [extract_route_tokens(c[0]) for c in col_headers[1:]]
            for r_i in range(matrix_header_row + 1, len(grid)):
                row = grid[r_i]
                if not row or len(row) < 2:
                    continue
                row_head = row[0][0]
                if "第二程優惠票價" in row_head or "注意" in row_head:
                    continue
                # Skip special section-fare sub-rows if a clearer full-fare row exists
                if "短途分段" in row_head or "淺水灣" in row_head or "深水灣" in row_head or "分段）" in row_head:
                    continue
                leg1_tokens = extract_route_tokens(row_head)
                if not leg1_tokens:
                    continue
                for c_i, cell in enumerate(row[1:]):
                    if c_i >= len(col_routes):
                        break
                    # Skip special section-fare column headers too
                    col_raw = col_headers[c_i + 1][0]
                    if "短途分段" in col_raw:
                        continue
                    disc = parse_discount_cell(cell[0], is_leg2_fare_col=True)
                    if not disc:
                        continue
                    for r1, g1 in leg1_tokens:
                        for r2, g2 in col_routes[c_i]:
                            if r1 == r2 or (g1 and g1 == g2):
                                continue
                            results.append((OP_CTB, r1, "", OP_CTB, r2, "", disc[0], disc[1], 120, default_hub, dir_hint))
            continue

        # Detect Layout 1 (Single-Route 5/6-column table) vs Layout 2 (Two-Route Hub table)
        cur_main_route = ""
        cur_main_dest = ""
        cur_submode = None  # "OUT" or "IN" for Layout 1
        cur_op = default_op
        cur_dir = ""
        col_map = {}  # maps semantic names -> col index
        is_leg2_fare_col = False

        # Extract main route from title as fallback (e.g. "模板:城巴50線轉乘優惠計劃" -> "50")
        m_title_r = re.search(r"(?:城巴|過海隧巴|龍運巴士|九巴)([A-Z]?\d{1,3}[A-Z]{0,2})[線號]", title)
        fallback_main_route = m_title_r.group(1) if m_title_r else ""

        for row in grid:
            texts = [c[0] for c in row]
            full_line = " ".join(texts)
            is_banner = len(set(texts)) == 1 and len(row) >= 2 and row[0][1] >= 2

            if "注意事項" in full_line or "備註" == texts[0] or "轉乘計劃備註" in full_line or full_line.startswith("↑"):
                if "注意事項" in full_line or "轉乘計劃備註" in full_line:
                    break
                continue

            # Operator section banners inside joint hub tables (e.g. 將軍澳隧道: 九巴 / 城巴)
            if is_banner:
                btxt = texts[0].strip()
                if btxt == "九巴":
                    cur_op = OP_KMB
                    continue
                elif btxt in ("城巴", "新巴", "城巴／新巴"):
                    cur_op = OP_CTB
                    continue
                elif btxt == "龍運":
                    cur_op = OP_LWB
                    continue
                elif "日間路線" in btxt or "通宵路線" in btxt:
                    continue

                # Layout 1 Direction Banner: "50線（屯門（菁田及和田）→尖沙咀（九龍站））相關轉乘優惠"
                m_dir = re.search(r"([A-Z]?\d{1,3}[A-Z]{0,2})[線號]?[（(]([^→]+?)→([^）)]+)[）)]", btxt)
                if m_dir:
                    cur_main_route = m_dir.group(1)
                    cur_main_dest = norm_dest(m_dir.group(3))
                    continue

                # Layout 1 Sub-section Banner: "由50線（...）轉乘其他路線" or "由其他路線轉乘50線"
                if "轉乘其他路線" in btxt:
                    cur_submode = "OUT"
                    m_r = ROUTE_RE.search(btxt)
                    if m_r:
                        cur_main_route = m_r.group(0)
                    elif not cur_main_route:
                        cur_main_route = fallback_main_route
                    continue
                if "由其他路線轉乘" in btxt:
                    cur_submode = "IN"
                    m_r = ROUTE_RE.search(btxt)
                    if m_r:
                        cur_main_route = m_r.group(0)
                    elif not cur_main_route:
                        cur_main_route = fallback_main_route
                    continue

                # Direction banner in hub tables (e.g. "往港島方向", "東行（往市區）", "新界／九龍往港島")
                if any(k in btxt for k in ["往港島", "往九龍", "往新界", "東行", "西行", "北行", "南行", "方向"]):
                    cur_dir = btxt[:20]
                    continue
                continue

            # Header row detection
            if any(h in texts for h in ("轉往路線", "轉自路線", "第一程路線")):
                col_map = {}
                is_leg2_fare_col = False
                for idx, h in enumerate(texts):
                    if h in ("轉往路線", "轉自路線"):
                        col_map["partner"] = idx
                    elif h == "第一程路線":
                        col_map["leg1"] = idx
                    elif h == "第二程路線":
                        col_map["leg2"] = idx
                    elif h in ("目的地", "出發地"):
                        col_map["dest"] = idx
                    elif h == "方向":
                        col_map["dir"] = idx
                    elif any(k in h for k in ("優惠", "車資", "車費", "折扣")):
                        col_map["disc"] = idx
                        if "第二程車資" in h or "第二程車費" in h or "第二程優惠票價" in h:
                            is_leg2_fare_col = True
                    elif any(k in h for k in ("轉乘地點", "轉車站")):
                        col_map["xc"] = idx
                    elif "時限" in h:
                        col_map["time"] = idx
                continue

            if not col_map or "disc" not in col_map:
                continue
            if col_map["disc"] >= len(texts):
                continue

            disc = parse_discount_cell(texts[col_map["disc"]], is_leg2_fare_col=is_leg2_fare_col)
            if not disc:
                continue

            t_lim = parse_time_limit(texts[col_map["time"]] if "time" in col_map and col_map["time"] < len(texts) else "", 120)
            xc = clean_xchange(texts[col_map["xc"]] if "xc" in col_map and col_map["xc"] < len(texts) else "", default_hub)
            row_dir = texts[col_map["dir"]] if "dir" in col_map and col_map["dir"] < len(texts) else cur_dir

            # Layout 1 row (Single-route OUT / IN)
            if "partner" in col_map and cur_submode in ("OUT", "IN"):
                main_r = cur_main_route or fallback_main_route
                if not main_r:
                    continue
                p_tokens = extract_route_tokens(texts[col_map["partner"]])
                p_dest = norm_dest(texts[col_map["dest"]] if "dest" in col_map and col_map["dest"] < len(texts) else "")
                for pr, _ in p_tokens:
                    if pr == main_r:
                        continue
                    if cur_submode == "OUT":
                        results.append((cur_op, main_r, cur_main_dest, cur_op, pr, p_dest, disc[0], disc[1], t_lim, xc, row_dir))
                    else:
                        results.append((cur_op, pr, "", cur_op, main_r, cur_main_dest, disc[0], disc[1], t_lim, xc, row_dir))

            # Layout 2 row (Two-route Hub table)
            elif "leg1" in col_map and "leg2" in col_map:
                i1, i2 = col_map["leg1"], col_map["leg2"]
                if i1 >= len(texts) or i2 >= len(texts):
                    continue
                l1_tokens = extract_route_tokens(texts[i1])
                l2_tokens = extract_route_tokens(texts[i2])
                l2_dest = norm_dest(texts[col_map["dest"]] if "dest" in col_map and col_map["dest"] < len(texts) else "")
                # If leg1 & leg2 share the exact same colspan=2 cell, it's a mutual interchange set
                for r1, g1 in l1_tokens:
                    for r2, g2 in l2_tokens:
                        if r1 == r2 or (g1 and g1 == g2):
                            continue
                        results.append((cur_op, r1, "", cur_op, r2, l2_dest, disc[0], disc[1], t_lim, xc, row_dir))

    return results


def collect_target_templates():
    members = []
    cmcontinue = None
    while True:
        p = {"action": "query", "list": "categorymembers", "cmtitle": "分類:轉乘計劃資訊模板", "cmlimit": "500"}
        if cmcontinue:
            p["cmcontinue"] = cmcontinue
        res = wiki_api(p)
        members.extend(x["title"] for x in res["query"]["categorymembers"])
        if "continue" in res:
            cmcontinue = res["continue"]["cmcontinue"]
        else:
            break

    # Select ALL Citybus, Cross-Harbour, Long Win, and Major Hub/Cross-Operator templates!
    # (KMB-only individual routes are already covered 100% by official KMB BBI_routeF1/B1.js + Schema 2026.1 5 hubs.)
    selected = []
    skip_titles = {
        "模板:巴士轉乘優惠",
        "模板:曾設立的港鐵及專綫小巴轉乘計劃",
        "模板:港鐵及專綫小巴轉乘計劃",
        "模板:香港仔隧道 (北行) 轉乘優惠",
        "模板:香港仔隧道 (南行) 轉乘優惠",
        "模板:瑪麗醫院 (北行) 轉乘優惠",
        "模板:瑪麗醫院 (南行) 轉乘優惠",
        "模板:大欖隧道轉車站 (北行) 轉乘優惠",
        "模板:大欖隧道轉車站 (南行) 轉乘優惠",
        "模板:大欖隧道轉車站轉乘優惠",
        "模板:城門隧道轉車站轉乘優惠",
        "模板:屯門公路轉車站轉乘優惠",
        "模板:大老山隧道轉車站轉乘優惠",
        "模板:青沙公路轉車站轉乘優惠",
    }
    hub_whitelist = {
        "模板:將軍澳隧道轉車站轉乘優惠",
        "模板:將藍隧道轉車站轉乘優惠",
        "模板:海底隧道轉乘優惠計劃",
        "模板:東區海底隧道轉乘優惠計劃",
        "模板:西區海底隧道轉乘優惠計劃",
        "模板:香港仔隧道轉乘優惠",
        "模板:瑪麗醫院轉乘優惠",
        "模板:屯門赤鱲角隧道轉乘優惠",
        "模板:九巴與香港電車轉乘優惠計劃",
        "模板:九巴與進智公交轉乘優惠計劃",
    }
    for m in members:
        if m in skip_titles:
            continue
        t = m.replace("模板:", "")
        if (
            m in hub_whitelist
            or t.startswith("城巴")
            or t.startswith("新巴")
            or t.startswith("過海")
            or t.startswith("龍運")
        ):
            selected.append(m)
    return sorted(set(selected))


def fetch_and_parse(title: str):
    for attempt in range(2):
        try:
            params = {"action": "parse", "page": title, "prop": "text", "format": "json"}
            url = f"{API_URL}?{urllib.parse.urlencode(params)}"
            req = urllib.request.Request(url, headers={"User-Agent": "HkTransitApp-BBI-Builder/1.0"})
            with urllib.request.urlopen(req, timeout=12) as resp:
                res = json.loads(resp.read().decode("utf-8"))
            html = res.get("parse", {}).get("text", {}).get("*", "")
            if not html:
                return (title, [], None)
            return (title, parse_template_tables(title, html), None)
        except Exception as e:
            if attempt == 1:
                return (title, [], str(e))


def main():
    titles = collect_target_templates()
    print(f"Fetching & parsing {len(titles)} Hong Kong Bus Wiki BBI templates...", flush=True)

    all_rules = []
    errors = []
    empty_templates = 0
    done = 0

    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
        futs = [ex.submit(fetch_and_parse, t) for t in titles]
        for fut in concurrent.futures.as_completed(futs):
            title, rules, err = fut.result()
            done += 1
            if err:
                errors.append((title, err))
            elif not rules:
                empty_templates += 1
            else:
                all_rules.extend(rules)
            if done % 40 == 0 or done == len(titles):
                print(f"  Progress: {done}/{len(titles)} templates ({len(all_rules)} rules, {len(errors)} errs)", flush=True)

    print(f"Fetched {len(titles)} templates: {len(all_rules)} raw rules, {len(errors)} errors, {empty_templates} empty", flush=True)
    if errors:
        print("Sample errors:", errors[:5])

    # Deduplicate by (l1_op, l1_r, l1_d, l2_op, l2_r, l2_d, xchange, dir_hint)
    # Prefer more specific operator & lower payable / higher discount when identical key collides
    dedup = {}
    for rec in all_rules:
        l1_op, l1_r, l1_d, l2_op, l2_r, l2_d, mode, amt, t_lim, xc, d_hint = rec
        if not l1_r or not l2_r or l1_r == l2_r:
            continue
        key = (l1_r, l1_d, l2_r, l2_d, xc, d_hint)
        prev = dedup.get(key)
        if prev is None:
            dedup[key] = rec
        else:
            # Prefer specific operator over OP_ANY
            if prev[0] == OP_ANY and l1_op != OP_ANY:
                dedup[key] = rec

    dest_pool = {"": 0}
    dest_list = [""]
    xc_pool = {"": 0}
    xc_list = [""]
    dir_pool = {"": 0}
    dir_list = [""]

    def intern(val: str, pool: dict, lst: list) -> int:
        idx = pool.get(val)
        if idx is None:
            idx = len(lst)
            pool[val] = idx
            lst.append(val)
        return idx

    # Structure: rules[l1_route] = list of [l1Op, l1DestIdx, l2Op, l2Route, l2DestIdx, mode, amt, tLim, xcIdx, dirIdx]
    by_leg1 = {}
    mode_counts = {}
    op_counts = {}
    for rec in dedup.values():
        l1_op, l1_r, l1_d, l2_op, l2_r, l2_d, mode, amt, t_lim, xc, d_hint = rec
        by_leg1.setdefault(l1_r, []).append([
            l1_op,
            intern(l1_d, dest_pool, dest_list),
            l2_op,
            l2_r,
            intern(l2_d, dest_pool, dest_list),
            mode,
            round(float(amt), 2),
            int(t_lim),
            intern(xc, xc_pool, xc_list),
            intern(d_hint, dir_pool, dir_list),
        ])
        mode_counts[mode] = mode_counts.get(mode, 0) + 1
        op_counts[l1_op] = op_counts.get(l1_op, 0) + 1

    out_obj = {
        "v": 1,
        "source": "hkbus.fandom.com",
        "dests": dest_list,
        "xchanges": xc_list,
        "dirs": dir_list,
        "rules": by_leg1,
    }

    os.makedirs("assets", exist_ok=True)
    out_path = "assets/hkbus_wiki_bbi.bin"
    raw_bytes = json.dumps(out_obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    gz_bytes = gzip.compress(raw_bytes, compresslevel=9)
    with open(out_path, "wb") as f:
        f.write(gz_bytes)

    total_final = sum(len(v) for v in by_leg1.values())
    print(f"Compiled {total_final} deduplicated HK Bus Wiki BBI rules across {len(by_leg1)} leg-1 routes")
    print(f"Modes: {mode_counts}")
    print(f"Leg-1 Ops: {op_counts}")
    print(f"Unique dests={len(dest_list)}, xchanges={len(xc_list)}, dirs={len(dir_list)}")
    print(f"Asset size: {len(gz_bytes)/1024:.1f} KB (raw {len(raw_bytes)/1024:.1f} KB) -> {out_path}")

    # Spot-check key pairs!
    print("\n=== Spot checks ===")
    for r1, r2 in [
        ("793", "798"), ("694", "793"), ("104", "101"), ("601", "682"),
        ("962X", "5B"), ("970", "73"), ("37A", "770"), ("7", "970"),
        ("50", "20"), ("A29", "792M"), ("792M", "MTR"), ("581", "MTR"),
        ("960", "TRAM"), ("960", "4A"), ("E31", "A41"), ("78C", "682"),
    ]:
        hits = [x for x in by_leg1.get(r1, []) if x[3] == r2]
        print(f"  {r1} -> {r2}: {len(hits)} hits", [(x[5], x[6], x[7], xc_list[x[8]], dir_list[x[9]]) for x in hits[:2]])


if __name__ == "__main__":
    main()
