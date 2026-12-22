"""Leakage-free feature schema for the US CRSS person-level injury-severity model.

Unit of analysis: one person involved in a police-reported US crash (NHTSA CRSS).
Question answered: *given a crash with these road, vehicle and protection conditions,
how likely is this person to be seriously or fatally injured?*  This is the
crash-notification / field-triage setting (CDC field triage and AACN algorithms use the
same kind of inputs): everything here is known at the scene before any medical
assessment, and nothing is derived from any person's injury outcome.

Raw NHTSA codes are mapped to a small set of readable category codes that the app sends
back verbatim. Every categorical feature keeps an explicit ``unknown`` level so that
unrecorded values are never silently imputed from other (possibly outcome-linked) fields.
"""
from __future__ import annotations

import math
from collections.abc import Mapping

import numpy as np
import pandas as pd

# --- Target -----------------------------------------------------------------------------
# KABCO police injury scale: O no apparent, C possible, B suspected minor,
# A suspected serious, K fatal. 5 (injured, unknown severity), 6 (died before the crash)
# and 9 (unknown) cannot be labelled and are dropped.
#   Uninjured = O, Minor = C + B, Serious = A, Fatal = K
CLASSES: tuple[str, ...] = ("Uninjured", "Minor", "Serious", "Fatal")
INJ_SEV_TO_CLASS = {0: 0, 1: 1, 2: 1, 3: 2, 4: 3}
INJURED_CLASSES: tuple[str, ...] = ("Minor", "Serious", "Fatal")
SEVERE_CLASSES: tuple[str, ...] = ("Serious", "Fatal")

# --- Inputs -----------------------------------------------------------------------------
OPTIONS: dict[str, tuple[str, ...]] = {
    # road, environment and time
    "region": ("northeast", "midwest", "south", "west"),
    "urbanicity": ("urban", "rural"),
    "day_of_week": ("1", "2", "3", "4", "5", "6", "7", "unknown"),
    "light": ("daylight", "dawn_dusk", "dark_lit", "dark_unlit", "unknown"),
    "weather": ("clear", "cloudy", "rain", "snow_sleet", "fog", "other", "unknown"),
    "surface": ("dry", "wet", "snow_ice", "other", "unknown"),
    "alignment": ("straight", "curve", "unknown"),
    "junction": ("non_junction", "intersection", "driveway", "interchange", "other", "unknown"),
    "trafficway": ("undivided", "divided", "one_way", "ramp", "unknown"),
    # vehicle, crash physics
    "road_user": ("car", "suv", "van", "pickup", "large_truck", "bus", "motorcycle",
                  "pedestrian", "cyclist", "other"),
    "counterpart": ("none", "car", "light_truck", "heavy", "motorcycle", "other"),
    "collision_type": ("rear_end", "head_on", "angle", "sideswipe", "other_vehicle", "fixed_object",
                       "rollover", "pedestrian_cyclist", "parked_vehicle", "other", "unknown"),
    "impact_point": ("front", "left", "right", "rear", "top_under", "non_collision", "unknown"),
    "rollover": ("no", "yes", "unknown"),
    "vehicles_involved": ("1", "2", "3_plus"),
    # person and protection
    "person_role": ("driver", "front_passenger", "rear_passenger", "other_occupant", "non_motorist"),
    "age_group": ("0_14", "15_24", "25_44", "45_64", "65_74", "75_plus", "unknown"),
    "sex": ("male", "female", "unknown"),
    "protection": ("belt", "child_seat", "none", "helmet", "no_helmet", "not_applicable", "unknown"),
    "airbag": ("deployed", "not_deployed", "not_applicable", "unknown"),
    "ejection": ("not_ejected", "ejected", "not_applicable", "unknown"),
}
CATEGORICAL: tuple[str, ...] = tuple(OPTIONS)
NUMERIC_BOUNDS: dict[str, tuple[float, float]] = {
    "hour": (0, 23),
    "speed_limit": (5, 85),
    "vehicle_age": (0, 40),
}
NUMERIC: tuple[str, ...] = tuple(NUMERIC_BOUNDS)
FEATURES: tuple[str, ...] = CATEGORICAL + NUMERIC

FEATURE_GROUPS: dict[str, tuple[str, ...]] = {
    "road_time": ("region", "urbanicity", "hour", "day_of_week", "light", "weather", "surface",
                  "speed_limit", "alignment", "junction", "trafficway"),
    "vehicle_crash": ("road_user", "counterpart", "collision_type", "impact_point", "rollover",
                      "vehicles_involved", "vehicle_age"),
    "person_protection": ("person_role", "age_group", "sex", "protection", "airbag", "ejection"),
}

# Fields that are never model inputs, and why. Kept in metadata for the audit trail.
EXCLUDED_FIELDS: dict[str, str] = {
    "INJ_SEV / INJSEV_IM": "target (and its imputation)",
    "MAX_SEV / MAX_VSEV / NUM_INJ / NUM_INJV": "aggregates of injury outcomes in the crash or vehicle",
    "HOSPITAL": "transport to hospital happens because of the injury",
    "STRATUM / PSU / PSUSTRAT / WEIGHT": "CRSS sampling strata are defined by crash severity",
    "*_IM imputed fields": "NHTSA imputation models condition on crash severity",
    "M_HARM": "most harmful event is chosen by the severity it caused",
    "TOWED / DEFORMED": "post-crash vehicle disposition and damage assessment",
    "ALC_RES / ALC_STATUS / ATST_TYP / DRUGS / DRINKING": "testing is ordered more often after severe crashes",
    "SPEEDREL / DR_SF* / VEH_SC*": "police judgements recorded with investigation depth that rises with severity",
}

DEFAULT_SCENARIO: dict[str, object] = {
    "region": "south", "urbanicity": "urban", "day_of_week": "4", "light": "daylight",
    "weather": "clear", "surface": "dry", "alignment": "straight", "junction": "intersection",
    "trafficway": "undivided", "road_user": "car", "counterpart": "car",
    "collision_type": "angle", "impact_point": "front", "rollover": "no",
    "vehicles_involved": "2", "person_role": "driver", "age_group": "25_44", "sex": "male",
    "protection": "belt", "airbag": "not_deployed", "ejection": "not_ejected",
    "hour": 17, "speed_limit": 35, "vehicle_age": 8,
}


# --- Raw NHTSA code mapping ----------------------------------------------------------------
def _lookup(values: pd.Series, table: Mapping[int, str], default: str = "unknown") -> pd.Series:
    codes = pd.to_numeric(values, errors="coerce")
    return codes.map(table).fillna(default).astype(str)


def _ranges(spec: Mapping[str, list[tuple[int, int]]]) -> dict[int, str]:
    out: dict[int, str] = {}
    for label, spans in spec.items():
        for low, high in spans:
            for code in range(low, high + 1):
                out[code] = label
    return out


VEHICLE_CLASS = _ranges({
    "car": [(1, 13), (17, 17)],
    "suv": [(14, 16), (19, 19)],
    "van": [(20, 29)],
    "pickup": [(30, 49)],
    "bus": [(50, 59)],
    "large_truck": [(60, 79)],
    "motorcycle": [(80, 89)],
})
COUNTERPART_CLASS = {
    **{c: "car" for c in range(1, 14)}, 17: "car",
    **{c: "light_truck" for c in range(14, 50) if c != 17},
    **{c: "heavy" for c in range(50, 80)},
    **{c: "motorcycle" for c in range(80, 90)},
}


def _road_user(per_typ: pd.Series, body: pd.Series) -> pd.Series:
    occupant = per_typ.isin([1, 2, 3, 9])
    vehicle = _lookup(body, VEHICLE_CLASS, default="other")
    out = pd.Series("other", index=per_typ.index)
    out[occupant] = vehicle[occupant]
    out[per_typ.isin([5, 8, 10])] = "pedestrian"
    out[per_typ.isin([6, 7])] = "cyclist"
    return out


def _person_role(per_typ: pd.Series, seat: pd.Series) -> pd.Series:
    out = pd.Series("other_occupant", index=per_typ.index)
    out[per_typ == 1] = "driver"
    passenger = per_typ == 2
    out[passenger & seat.isin([12, 13, 18, 19])] = "front_passenger"
    out[passenger & seat.between(21, 59)] = "rear_passenger"
    out[~per_typ.isin([1, 2, 3, 9])] = "non_motorist"
    return out


def _counterpart(per_typ: pd.Series, own_body: pd.Series, other_body: pd.Series) -> pd.Series:
    non_motorist = ~per_typ.isin([1, 2, 3, 9])
    other = pd.to_numeric(other_body, errors="coerce")
    occupant_side = _lookup(other, COUNTERPART_CLASS, default="other").where(other != -1, "none")
    struck_by = _lookup(own_body, COUNTERPART_CLASS, default="other")
    return struck_by.where(non_motorist, occupant_side)


def _collision_type(man_coll: pd.Series, harm_ev: pd.Series) -> pd.Series:
    by_manner = _lookup(man_coll, {1: "rear_end", 2: "head_on", 6: "angle", 7: "sideswipe", 8: "sideswipe",
                                   9: "other_vehicle", 10: "other_vehicle", 11: "other_vehicle"})
    fixed = list(range(17, 60)) + [93]
    by_event = _lookup(harm_ev, {1: "rollover", 8: "pedestrian_cyclist", 9: "pedestrian_cyclist",
                                 15: "pedestrian_cyclist", 14: "parked_vehicle",
                                 **{c: "fixed_object" for c in fixed},
                                 **{c: "other" for c in (2, 3, 5, 6, 7, 10, 11, 16, 45, 49, 51, 54, 72, 73,
                                                         74, 91)}})
    no_mv_collision = pd.to_numeric(man_coll, errors="coerce") == 0
    return by_event.where(no_mv_collision, by_manner)


def _impact_point(impact: pd.Series) -> pd.Series:
    return _lookup(impact, {
        0: "non_collision", 11: "front", 12: "front", 1: "front",
        2: "right", 3: "right", 4: "right", 81: "right", 82: "right", 83: "right",
        5: "rear", 6: "rear", 7: "rear",
        8: "left", 9: "left", 10: "left", 61: "left", 62: "left", 63: "left",
        13: "top_under", 14: "top_under",
    })


def _rollover(code: pd.Series, year: pd.Series) -> pd.Series:
    # 2019-2021: 1 tripped, 2 untripped, 9 rollover of unknown type.
    # 2022+:     3 rollover, 8 not applicable.
    c = pd.to_numeric(code, errors="coerce")
    yes = c.isin([1, 2, 3]) | ((c == 9) & (year <= 2021))
    out = pd.Series("unknown", index=code.index)
    out[c.isin([0, 8])] = "no"
    out[yes] = "yes"
    return out


def _protection(per_typ: pd.Series, road_user: pd.Series, rest: pd.Series, helmet: pd.Series) -> pd.Series:
    belt = _lookup(rest, {1: "belt", 2: "belt", 3: "belt", 6: "belt", 8: "belt",
                          4: "child_seat", 10: "child_seat", 11: "child_seat", 12: "child_seat",
                          7: "none", 20: "none", 96: "not_applicable"})
    helm = _lookup(helmet, {5: "helmet", 16: "helmet", 19: "helmet", 17: "no_helmet", 96: "not_applicable"})
    out = belt.where(road_user != "motorcycle", helm)
    out[~per_typ.isin([1, 2, 3, 9])] = "not_applicable"
    return out


def _age_group(age: pd.Series) -> pd.Series:
    a = pd.to_numeric(age, errors="coerce")
    a = a.where(a.between(0, 120))
    bins = [-1, 14, 24, 44, 64, 74, 200]
    labels = ["0_14", "15_24", "25_44", "45_64", "65_74", "75_plus"]
    return pd.cut(a, bins=bins, labels=labels).astype(object).fillna("unknown").astype(str)


def _numeric(values: pd.Series, low: float, high: float) -> pd.Series:
    v = pd.to_numeric(values, errors="coerce").astype(float)
    return v.where(v.between(low, high))


def engineer(raw: pd.DataFrame) -> pd.DataFrame:
    """Map joined raw CRSS columns (crss_etl.py output) to model features."""
    per_typ = pd.to_numeric(raw["PER_TYP"], errors="coerce")
    road_user = _road_user(per_typ, raw["V_BODY_TYP"])
    year = pd.to_numeric(raw["YEAR"], errors="coerce")
    mod_year = pd.to_numeric(raw["V_MOD_YEAR"], errors="coerce")
    vehicle_age = (year - mod_year).where(mod_year.between(1900, 2100))
    total = pd.to_numeric(raw["VE_TOTAL"], errors="coerce")

    out = pd.DataFrame({
        "region": _lookup(raw["REGION"], {1: "northeast", 2: "midwest", 3: "south", 4: "west"}),
        "urbanicity": _lookup(raw["URBANICITY"], {1: "urban", 2: "rural"}),
        "day_of_week": _lookup(raw["DAY_WEEK"], {d: str(d) for d in range(1, 8)}),
        "light": _lookup(raw["LGT_COND"], {1: "daylight", 4: "dawn_dusk", 5: "dawn_dusk",
                                           3: "dark_lit", 2: "dark_unlit"}),
        "weather": _lookup(raw["WEATHER"], {1: "clear", 10: "cloudy", 2: "rain", 3: "snow_sleet",
                                             4: "snow_sleet", 11: "snow_sleet", 12: "snow_sleet",
                                             5: "fog", 6: "other", 7: "other", 8: "other"}),
        "surface": _lookup(raw["V_VSURCOND"], {1: "dry", 2: "wet", 6: "wet", 3: "snow_ice", 4: "snow_ice",
                                               10: "snow_ice", 5: "other", 7: "other", 8: "other",
                                               11: "other"}),
        "alignment": _lookup(raw["V_VALIGN"], {1: "straight", 2: "curve", 3: "curve", 4: "curve"}),
        "junction": _lookup(raw["RELJCT2"], {1: "non_junction", 2: "intersection", 3: "intersection",
                                             4: "driveway", 8: "driveway", 5: "interchange",
                                             17: "interchange", 18: "interchange", 19: "interchange",
                                             20: "interchange", 6: "other", 7: "other", 16: "other"}),
        "trafficway": _lookup(raw["V_VTRAFWAY"], {1: "undivided", 5: "undivided", 2: "divided", 3: "divided",
                                                  7: "divided", 4: "one_way", 6: "ramp"}),
        "road_user": road_user,
        "counterpart": _counterpart(per_typ, raw["V_BODY_TYP"], raw["OTHER_BODY_TYP"]),
        "collision_type": _collision_type(raw["MAN_COLL"], raw["HARM_EV"]),
        "impact_point": _impact_point(raw["V_IMPACT1"]),
        "rollover": _rollover(raw["V_ROLLOVER"], year),
        "vehicles_involved": np.where(total >= 3, "3_plus", np.where(total == 2, "2", "1")),
        "person_role": _person_role(per_typ, pd.to_numeric(raw["SEAT_POS"], errors="coerce")),
        "age_group": _age_group(raw["AGE"]),
        "sex": _lookup(raw["SEX"], {1: "male", 2: "female"}),
        "protection": _protection(per_typ, road_user, raw["REST_USE"], raw["HELM_USE"]),
        "airbag": _lookup(raw["AIR_BAG"], {**{c: "deployed" for c in (1, 2, 3, 7, 8, 9)},
                                           20: "not_deployed", 28: "not_deployed", 97: "not_applicable"}),
        "ejection": _lookup(raw["EJECTION"], {0: "not_ejected", 1: "ejected", 2: "ejected", 3: "ejected",
                                              8: "not_applicable"}),
        "hour": _numeric(raw["HOUR"], *NUMERIC_BOUNDS["hour"]),
        "speed_limit": _numeric(raw["V_VSPD_LIM"], *NUMERIC_BOUNDS["speed_limit"]),
        "vehicle_age": _numeric(vehicle_age.clip(lower=0), *NUMERIC_BOUNDS["vehicle_age"]),
    }, index=raw.index)
    for name, levels in OPTIONS.items():
        bad = ~out[name].isin(levels)
        if bad.any():
            raise ValueError(f"{name}: unmapped levels {sorted(out.loc[bad, name].unique())[:5]}")
    return out[list(FEATURES)]


def target(raw: pd.DataFrame) -> pd.Series:
    """Class index into CLASSES; NaN where severity is unknown."""
    return pd.to_numeric(raw["INJ_SEV"], errors="coerce").map(INJ_SEV_TO_CLASS)


# --- Inference-time validation --------------------------------------------------------------
def validate_payload(payload: Mapping[str, object], features: tuple[str, ...] | list[str] = FEATURES,
                     options: Mapping[str, list[str] | tuple[str, ...]] | None = None,
                     bounds: Mapping[str, tuple[float, float]] | None = None) -> dict:
    """Return a clean feature dict or raise ValueError with a readable message."""
    if not isinstance(payload, Mapping):
        raise ValueError("inputs must be a JSON object")
    options = options or OPTIONS
    bounds = bounds or NUMERIC_BOUNDS
    missing = [f for f in features if f not in payload]
    extra = [k for k in payload if k not in features]
    if missing or extra:
        raise ValueError(f"Input fields do not match model: missing={sorted(missing)}, extra={sorted(extra)}")
    clean: dict[str, object] = {}
    for name in features:
        value = payload[name]
        if name in bounds:
            if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
                raise ValueError(f"{name} must be a finite number")
            low, high = bounds[name]
            if not low <= float(value) <= high:
                raise ValueError(f"{name} must be between {low:g} and {high:g}")
            if name == "hour" and float(value) % 1:
                raise ValueError("hour must be an integer from 0 to 23")
            clean[name] = float(value)
        else:
            code = str(value).strip() if isinstance(value, (str, int)) and not isinstance(value, bool) else None
            if code is None or code not in options[name]:
                raise ValueError(f"Invalid {name}: {value!r}; expected one of {list(options[name])}")
            clean[name] = code
    return clean


NON_MOTORIST_USERS = ("pedestrian", "cyclist")
PROTECTION_BY_KIND: dict[str, tuple[str, ...]] = {
    "non_motorist": ("not_applicable", "unknown"),
    "motorcycle": ("helmet", "no_helmet", "unknown"),
    "enclosed": ("belt", "child_seat", "none", "unknown"),
}


def road_user_kind(road_user: object) -> str:
    value = str(road_user)
    if value in NON_MOTORIST_USERS:
        return "non_motorist"
    return "motorcycle" if value == "motorcycle" else "enclosed"


def coherence_issues(payload: Mapping[str, object]) -> list[str]:
    """Input combinations that never occur together in CRSS (the model still scores them)."""
    kind = road_user_kind(payload.get("road_user"))
    issues = []
    if (kind == "non_motorist") != (payload.get("person_role") == "non_motorist"):
        issues.append("person_role does not match road_user")
    if payload.get("protection") not in PROTECTION_BY_KIND[kind]:
        issues.append("protection does not match road_user")
    for name in ("airbag", "ejection"):
        value = payload.get(name)
        if kind == "non_motorist" and value not in ("not_applicable", "unknown"):
            issues.append(f"{name} does not apply to pedestrians or cyclists")
        if kind == "enclosed" and value == "not_applicable":
            issues.append(f"{name} should be recorded for vehicle occupants")
    return issues
