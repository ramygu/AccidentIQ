#!/usr/bin/env python3
"""Aggregate NHTSA CRSS person records into Resources/data/us_stats.json for the Insights screen.

All counts are survey-weighted national estimates (CRSS WEIGHT), so they describe US
police-reported crashes rather than the CRSS sample. Every severity array is
[fatal, serious, minor, uninjured] persons (KABCO K, A, B+C, O); unknown severity is skipped.

    road_accident_ml_starter/.venv/bin/python RoadRiskAtlas/tools/prepare_us_stats.py
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np
import pandas as pd

HERE = Path(__file__).resolve().parent
STARTER = HERE.parents[1] / "road_accident_ml_starter"
DIMENSIONS = ("road_user", "collision_type", "protection", "airbag", "ejection", "light", "weather", "surface",
              "junction", "urbanicity", "region", "age_group", "speed_limit", "hour", "day_of_week")
CLASS_ORDER = (3, 2, 1, 0)  # fatal, serious, minor, uninjured (features.CLASSES indices)
MIN_SPEED_SHARE = 0.002


def severity_counts(frame: pd.DataFrame, key: pd.Series) -> dict[str, list[int]]:
    table = frame.groupby([key, frame["_y"]])["_w"].sum().unstack(fill_value=0.0)
    out = {}
    for code, row in table.iterrows():
        out[str(code)] = [int(round(row.get(c, 0.0))) for c in CLASS_ORDER]
    return out


def build(parquet: Path) -> dict:
    sys.path.insert(0, str(STARTER))
    from features import engineer, target

    raw = pd.read_parquet(parquet)
    weight = pd.to_numeric(raw["WEIGHT"], errors="coerce").fillna(0.0)
    crashes = raw.assign(_w=weight).drop_duplicates(["YEAR", "CASENUM"])
    y = target(raw)
    keep = y.notna()
    X = engineer(raw[keep])
    frame = X.assign(_y=y[keep].astype(int).to_numpy(), _w=weight[keep].to_numpy(),
                     _year=raw.loc[keep, "YEAR"].to_numpy(), _day=raw.loc[keep, "DAY_WEEK"].to_numpy(),
                     _hour=raw.loc[keep, "HOUR"].to_numpy())

    dims = {}
    for name in DIMENSIONS:
        column = frame[name]
        if name == "speed_limit":
            column = (np.round(column / 5) * 5).astype("Int64").astype(str)
        elif name == "hour":
            column = column.astype("Int64").astype(str)
        counts = severity_counts(frame, column)
        counts = {k: v for k, v in counts.items() if k not in ("unknown", "<NA>", "nan")}
        if name == "speed_limit":
            total = sum(sum(v) for v in counts.values())
            counts = {k: v for k, v in counts.items() if sum(v) >= MIN_SPEED_SHARE * total}
        dims[name] = counts

    heatmap = [[[0, 0, 0, 0] for _ in range(24)] for _ in range(7)]
    timed = frame[frame["_day"].between(1, 7) & frame["_hour"].between(0, 23)]
    grouped = timed.groupby(["_day", "_hour", "_y"])["_w"].sum()
    for (day, hour, cls), value in grouped.items():
        heatmap[int(day) - 1][int(hour)][CLASS_ORDER.index(int(cls))] = int(round(value))

    years = sorted(int(v) for v in frame["_year"].unique())
    return {
        "source": f"NHTSA CRSS {years[0]}–{years[-1]} · survey-weighted national estimates",
        "unit": "persons",
        "years": years,
        "samplePersons": int(len(frame)),
        "sampleCrashes": int(len(crashes)),
        "totalCrashes": int(round(crashes["_w"].sum())),
        "crashesByYear": {str(k): int(round(v)) for k, v in crashes.groupby("YEAR")["_w"].sum().items()},
        "yearly": severity_counts(frame, frame["_year"]),
        "dims": dims,
        "heatmap": heatmap,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, default=STARTER / "data/crss/crss_persons.parquet")
    parser.add_argument("--out", type=Path, default=HERE.parent / "Resources/data/us_stats.json")
    args = parser.parse_args(argv)
    stats = build(args.data)
    args.out.write_text(json.dumps(stats, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"Wrote {args.out} ({args.out.stat().st_size / 1024:.0f} KB): {stats['source']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
