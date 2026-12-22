#!/usr/bin/env python3
"""Build the world datasets that the macOS app bundles (offline at run time).

Sources (all downloaded live, nothing is invented):
  * WHO Global Health Observatory, indicator RS_198 – estimated road traffic death
    rate per 100 000 population (both sexes / male / female, 2000-latest, with
    uncertainty intervals).           https://ghoapi.azureedge.net/api/RS_198
  * World Bank SP.POP.TOTL – total population (used to derive an *estimated* number
    of deaths = rate x population / 100 000).
  * datasets/geo-countries (Natural Earth based) – country borders.

Outputs (Resources/data):
  world_stats.json   per-country time series + regional/global aggregates
  world_geo.json     simplified country polygons (coordinates x100, integers)
"""
from __future__ import annotations

import json
import math
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = Path(__file__).resolve().parent / "cache"
OUT = ROOT / "Resources" / "data"
CACHE.mkdir(exist_ok=True)
OUT.mkdir(parents=True, exist_ok=True)

URLS = {
    "who.json": "https://ghoapi.azureedge.net/api/RS_198",
    "pop.json": "https://api.worldbank.org/v2/country/all/indicator/SP.POP.TOTL?format=json&per_page=20000&date=2000:2023",
    "geo.json": "https://raw.githubusercontent.com/datasets/geo-countries/main/data/countries.geojson",
}


def fetch(name: str):
    path = CACHE / name
    if not path.exists() or path.stat().st_size == 0:
        print("downloading", name, file=sys.stderr)
        req = urllib.request.Request(URLS[name], headers={"User-Agent": "RoadRiskAtlas/1.0"})
        with urllib.request.urlopen(req, timeout=120) as r:
            path.write_bytes(r.read())
    return json.loads(path.read_text(encoding="utf-8"))


# ----------------------------------------------------------------- geometry
def dp(points, tol):
    """Iterative Douglas-Peucker for an open polyline."""
    n = len(points)
    if n < 3:
        return points
    keep = [False] * n
    keep[0] = keep[-1] = True
    stack = [(0, n - 1)]
    while stack:
        a, b = stack.pop()
        ax, ay = points[a]
        bx, by = points[b]
        dx, dy = bx - ax, by - ay
        norm = dx * dx + dy * dy
        best, idx = -1.0, -1
        for i in range(a + 1, b):
            px, py = points[i]
            if norm == 0:
                d = (px - ax) ** 2 + (py - ay) ** 2
            else:
                t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / norm))
                d = (px - (ax + t * dx)) ** 2 + (py - (ay + t * dy)) ** 2
            if d > best:
                best, idx = d, i
        if best > tol * tol and idx > 0:
            keep[idx] = True
            stack.append((a, idx))
            stack.append((idx, b))
    return [p for p, k in zip(points, keep) if k]


def ring_area(ring):
    s = 0.0
    for (x1, y1), (x2, y2) in zip(ring, ring[1:] + ring[:1]):
        s += x1 * y2 - x2 * y1
    return s / 2


def ring_centroid(ring):
    a = ring_area(ring)
    if abs(a) < 1e-9:
        xs = [p[0] for p in ring]
        ys = [p[1] for p in ring]
        return sum(xs) / len(xs), sum(ys) / len(ys), 0.0
    cx = cy = 0.0
    for (x1, y1), (x2, y2) in zip(ring, ring[1:] + ring[:1]):
        f = x1 * y2 - x2 * y1
        cx += (x1 + x2) * f
        cy += (y1 + y2) * f
    return cx / (6 * a), cy / (6 * a), abs(a)


def simplify_geometry(geom, tol=0.005, min_area=0.00015):
    polys = geom["coordinates"] if geom["type"] == "MultiPolygon" else [geom["coordinates"]]
    out, best = [], (0.0, 0.0, 0.0)
    for poly in polys:
        rings = []
        for k, ring in enumerate(poly):
            pts = [(float(x), float(y)) for x, y, *_ in ring]
            if pts[0] == pts[-1]:
                pts = pts[:-1]
            if k == 0 and abs(ring_area(pts)) < min_area:
                rings = []
                break
            s = dp(pts + [pts[0]], tol)[:-1]
            if len(s) >= 3 and abs(ring_area(s)) > 1e-6:
                rings.append(s)
            elif k == 0:
                rings = []
                break
        if not rings:
            continue
        cx, cy, area = ring_centroid(rings[0])
        if area > best[2]:
            best = (cx, cy, area)
        out.append([[round(c * 1000) for p in r for c in p] for r in rings])
    return out, best


# ----------------------------------------------------------------- main
def main():
    who = fetch("who.json")["value"]
    pop_raw = fetch("pop.json")[1]
    geo = fetch("geo.json")["features"]

    pop = {}
    for r in pop_raw:
        if r["value"] is not None and r["countryiso3code"]:
            pop.setdefault(r["countryiso3code"], {})[int(r["date"])] = r["value"]

    sex_key = {"SEX_BTSX": "all", "SEX_MLE": "male", "SEX_FMLE": "female"}
    series, region_of = {}, {}
    for r in who:
        if r["NumericValue"] is None or r["Dim1"] not in sex_key:
            continue
        iso = r["SpatialDim"]
        series.setdefault(iso, {}).setdefault(sex_key[r["Dim1"]], {})[r["TimeDim"]] = (
            r["NumericValue"], r.get("Low"), r.get("High"))
        if r["SpatialDimType"] == "COUNTRY" and r.get("ParentLocation"):
            region_of[iso] = r["ParentLocation"]

    years = sorted({y for s in series.values() for y in s.get("all", {})})
    latest = years[-1]

    # geometry + names
    geo_out, geo_info = [], {}
    for f in geo:
        p = f["properties"]
        iso = p["ISO3166-1-Alpha-3"]
        if iso == "-99":
            if p["name"] == "Scarborough Reef":
                continue
            iso = "X_" + "".join(ch for ch in p["name"] if ch.isalnum())  # territories without ISO code
        polys, (cx, cy, _) = simplify_geometry(f["geometry"])
        if not polys:  # tiny island states: keep them with a finer tolerance
            polys, (cx, cy, _) = simplify_geometry(f["geometry"], tol=0.002, min_area=0.0)
        if not polys:
            continue
        iso2 = p.get("ISO3166-1-Alpha-2", "")
        if p["name"] == "Kosovo":
            iso2 = "XK"
        iso2 = iso2 if len(iso2) == 2 and iso2.isalpha() else ""
        geo_out.append({"iso": iso, "iso2": iso2, "name": p["name"], "polys": polys})
        geo_info[iso] = {"name": p["name"], "iso2": iso2, "lon": round(cx, 2), "lat": round(cy, 2)}

    countries = []
    for iso, s in series.items():
        if iso not in geo_info or "all" not in s:
            continue
        rate = [s["all"].get(y, (None,))[0] for y in years]
        deaths = []
        for y, rt in zip(years, rate):
            pp = pop.get(iso, {}).get(y)
            deaths.append(round(rt * pp / 1e5) if rt is not None and pp else None)
        last = s["all"].get(latest)
        entry = {
            "iso": iso,
            "iso2": geo_info[iso]["iso2"],
            "name": geo_info[iso]["name"],
            "region": region_of.get(iso, ""),
            "lat": geo_info[iso]["lat"],
            "lon": geo_info[iso]["lon"],
            "rate": rate,
            "deaths": deaths,
            "low": last[1] if last else None,
            "high": last[2] if last else None,
            "male": s.get("male", {}).get(latest, (None,))[0],
            "female": s.get("female", {}).get(latest, (None,))[0],
            "population": pop.get(iso, {}).get(latest),
        }
        countries.append(entry)
    countries.sort(key=lambda c: c["iso"])

    aggregates = {}
    for iso, s in series.items():
        if iso in geo_info or "all" not in s:
            continue
        aggregates[iso] = [s["all"].get(y, (None,))[0] for y in years]

    world = {
        "source": {
            "rates": "WHO Global Health Observatory – RS_198 (estimated road traffic death rate per 100 000 population)",
            "population": "World Bank – SP.POP.TOTL",
            "borders": "datasets/geo-countries (Natural Earth)",
            "note": "Estimated deaths = WHO modelled rate x World Bank population / 100 000 (derived).",
        },
        "years": years,
        "latestYear": latest,
        "countries": countries,
        "aggregates": aggregates,
    }
    (OUT / "world_stats.json").write_text(json.dumps(world, separators=(",", ":")), encoding="utf-8")
    (OUT / "world_geo.json").write_text(json.dumps(geo_out, separators=(",", ":")), encoding="utf-8")
    print("countries with data:", len(countries), "geo shapes:", len(geo_out))
    for name in ("world_stats.json", "world_geo.json"):
        print(name, round((OUT / name).stat().st_size / 1024), "KB")


if __name__ == "__main__":
    main()
