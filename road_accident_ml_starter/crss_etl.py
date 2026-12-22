"""Load NHTSA CRSS CSV releases and join accident + vehicle + person on CASENUM.

One output row per person involved in a police-reported crash. Occupants are joined
to their own vehicle (CASENUM, VEH_NO); pedestrians and cyclists (VEH_NO == 0) are
joined to the vehicle that struck them (CASENUM, STR_VEH).

Only *raw* NHTSA fields are read. The multiply-imputed ``*_IM`` columns are not used
because NHTSA's imputation models condition on crash severity, which would leak the
outcome into the features. Unknown codes are kept and mapped to an explicit
"unknown" category later (features.py).

    python crss_etl.py --raw data/crss/raw --out data/crss/crss_persons.parquet
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import pandas as pd

ACCIDENT_COLUMNS = [
    "CASENUM", "YEAR", "MONTH", "DAY_WEEK", "HOUR", "REGION", "URBANICITY",
    "HARM_EV", "MAN_COLL", "RELJCT1", "RELJCT2", "TYP_INT", "REL_ROAD", "WRK_ZONE",
    "LGT_COND", "WEATHER", "INT_HWY", "VE_TOTAL", "PEDS", "PERMVIT", "PERNOTMVIT",
    # audit / reporting only -- never model inputs (see features.EXCLUDED_FIELDS)
    "MAX_SEV", "WEIGHT", "STRATUM", "PSU", "PSUSTRAT",
]
VEHICLE_COLUMNS = [
    "CASENUM", "VEH_NO", "BODY_TYP", "MOD_YEAR", "VSPD_LIM", "VALIGN", "VPROFILE",
    "VSURCOND", "VTRAFWAY", "VNUM_LAN", "VTRAFCON", "IMPACT1", "ROLLOVER", "NUMOCCS",
    "P_CRASH1", "UNITTYPE", "FIRE_EXP",
    # audit only
    "DEFORMED", "TOWED", "M_HARM", "MAX_VSEV",
]
PERSON_COLUMNS = [
    "CASENUM", "VEH_NO", "PER_NO", "STR_VEH", "AGE", "SEX", "PER_TYP", "INJ_SEV",
    "SEAT_POS", "REST_USE", "REST_MIS", "HELM_USE", "AIR_BAG", "EJECTION", "LOCATION",
    # audit only
    "HOSPITAL", "DRINKING",
]


def find_table(year_dir: Path, name: str) -> Path:
    matches = [p for p in year_dir.rglob("*") if p.is_file() and p.name.lower() == f"{name}.csv"]
    if len(matches) != 1:
        raise FileNotFoundError(f"Expected one {name}.csv under {year_dir}, found {len(matches)}")
    return matches[0]


def read_table(path: Path, columns: list[str]) -> pd.DataFrame:
    header = pd.read_csv(path, nrows=0, encoding="latin-1").columns
    by_upper = {c.upper(): c for c in header}
    missing = [c for c in columns if c not in by_upper]
    if missing:
        raise KeyError(f"{path.name} is missing columns {missing}")
    frame = pd.read_csv(path, usecols=[by_upper[c] for c in columns], encoding="latin-1", low_memory=False)
    frame.columns = [c.upper() for c in frame.columns]
    return frame[columns]


def load_year(year_dir: Path) -> pd.DataFrame:
    accident = read_table(find_table(year_dir, "accident"), ACCIDENT_COLUMNS)
    vehicle = read_table(find_table(year_dir, "vehicle"), VEHICLE_COLUMNS)
    person = read_table(find_table(year_dir, "person"), PERSON_COLUMNS)

    if accident["CASENUM"].duplicated().any():
        raise ValueError(f"{year_dir}: duplicate CASENUM in accident table")
    if vehicle.duplicated(["CASENUM", "VEH_NO"]).any():
        raise ValueError(f"{year_dir}: duplicate (CASENUM, VEH_NO) in vehicle table")

    # Occupants use their own vehicle; non-motorists use the striking vehicle.
    person = person.assign(JOIN_VEH=person["VEH_NO"].where(person["VEH_NO"] > 0, person["STR_VEH"]))
    vehicle = vehicle.rename(columns={"VEH_NO": "JOIN_VEH"})
    vehicle = vehicle.rename(columns={c: f"V_{c}" for c in vehicle.columns if c not in ("CASENUM", "JOIN_VEH")})
    merged = person.merge(accident, on="CASENUM", how="inner", validate="many_to_one")
    merged = merged.merge(vehicle, on=["CASENUM", "JOIN_VEH"], how="left", validate="many_to_one")
    merged = merged.merge(counterpart_vehicle(vehicle), on=["CASENUM", "JOIN_VEH"], how="left",
                          validate="many_to_one")
    if len(merged) != len(person):
        raise ValueError(f"{year_dir}: join changed the number of person rows")
    return merged


def counterpart_vehicle(vehicle: pd.DataFrame) -> pd.DataFrame:
    """Body type of the heaviest *other* vehicle in the crash (crash partner mass)."""
    frame = vehicle[["CASENUM", "JOIN_VEH"]].assign(
        RANK=body_mass_rank(vehicle["V_BODY_TYP"]), BODY=vehicle["V_BODY_TYP"].fillna(99).astype(int))
    ordered = frame.sort_values(["CASENUM", "RANK", "JOIN_VEH"], ascending=[True, False, True])
    position = ordered.groupby("CASENUM").cumcount()
    first = ordered[position == 0].set_index("CASENUM")
    second = ordered[position == 1].set_index("CASENUM")
    top_veh = frame["CASENUM"].map(first["JOIN_VEH"])
    top_body = frame["CASENUM"].map(first["BODY"])
    runner_up = frame["CASENUM"].map(second["BODY"])
    # The heaviest other vehicle is the case's heaviest, unless this *is* that vehicle.
    other = top_body.where(frame["JOIN_VEH"] != top_veh, runner_up).fillna(-1).astype(int)
    return frame[["CASENUM", "JOIN_VEH"]].assign(OTHER_BODY_TYP=other)


def body_mass_rank(body: pd.Series) -> pd.Series:
    """Rough mass ordering of NHTSA BODY_TYP groups (heavier vehicles rank higher)."""
    b = body.fillna(99).astype(int)
    rank = pd.Series(1, index=body.index)
    rank[(b >= 1) & (b <= 13)] = 3  # passenger cars
    rank[(b >= 14) & (b <= 49)] = 4  # SUVs, vans, pickups, light trucks
    rank[(b >= 50) & (b <= 79)] = 5  # buses, medium/heavy trucks
    rank[(b >= 80) & (b <= 89)] = 2  # motorcycles, mopeds, ATVs
    return rank


def build(raw_root: Path) -> pd.DataFrame:
    years = sorted(p for p in raw_root.iterdir() if p.is_dir() and p.name.isdigit())
    if not years:
        raise FileNotFoundError(f"No year folders under {raw_root}")
    frames = []
    for year_dir in years:
        frame = load_year(year_dir)
        if (frame["YEAR"] != int(year_dir.name)).any():
            raise ValueError(f"{year_dir}: YEAR column does not match folder")
        print(f"{year_dir.name}: {len(frame):,} persons, {frame['CASENUM'].nunique():,} crashes", flush=True)
        frames.append(frame)
    return pd.concat(frames, ignore_index=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--raw", type=Path, default=Path("data/crss/raw"))
    parser.add_argument("--out", type=Path, default=Path("data/crss/crss_persons.parquet"))
    args = parser.parse_args(argv)
    data = build(args.raw)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    data.to_parquet(args.out, index=False)
    print(f"Wrote {len(data):,} rows -> {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
