import numpy as np
import pandas as pd
import pytest

from features import (CATEGORICAL, CLASSES, DEFAULT_SCENARIO, FEATURES, NUMERIC, OPTIONS, coherence_issues,
                      engineer, target, validate_payload)


def raw_row(**overrides):
    row = {
        "YEAR": 2023, "MONTH": 5, "DAY_WEEK": 4, "HOUR": 17, "REGION": 3, "URBANICITY": 1,
        "HARM_EV": 12, "MAN_COLL": 6, "RELJCT2": 2, "LGT_COND": 1, "WEATHER": 1, "VE_TOTAL": 2,
        "PER_TYP": 1, "SEAT_POS": 11, "AGE": 34, "SEX": 1, "REST_USE": 3, "HELM_USE": 20,
        "AIR_BAG": 20, "EJECTION": 0, "INJ_SEV": 0,
        "V_BODY_TYP": 4, "V_MOD_YEAR": 2015, "V_VSPD_LIM": 35, "V_VALIGN": 1, "V_VSURCOND": 1,
        "V_VTRAFWAY": 1, "V_IMPACT1": 12, "V_ROLLOVER": 0, "OTHER_BODY_TYP": 14,
    }
    row.update(overrides)
    return row


def engineered(**overrides):
    return engineer(pd.DataFrame([raw_row(**overrides)])).iloc[0]


def test_schema_is_consistent():
    assert FEATURES == CATEGORICAL + NUMERIC
    assert CLASSES == ("Uninjured", "Minor", "Serious", "Fatal")
    assert all(len(set(v)) == len(v) for v in OPTIONS.values())
    assert validate_payload(DEFAULT_SCENARIO)["hour"] == 17.0


def test_typical_car_driver_maps_to_readable_codes():
    row = engineered()
    assert row["road_user"] == "car" and row["person_role"] == "driver"
    assert row["counterpart"] == "light_truck" and row["collision_type"] == "angle"
    assert row["protection"] == "belt" and row["airbag"] == "not_deployed"
    assert row["vehicle_age"] == 8 and row["age_group"] == "25_44"


@pytest.mark.parametrize("year,code,expected", [
    (2019, 9, "yes"), (2021, 2, "yes"), (2022, 3, "yes"), (2022, 8, "no"), (2023, 9, "unknown"), (2020, 0, "no"),
])
def test_rollover_codes_change_in_2022(year, code, expected):
    assert engineered(YEAR=year, V_ROLLOVER=code)["rollover"] == expected


def test_pedestrian_uses_striking_vehicle_and_has_no_occupant_protection():
    row = engineered(PER_TYP=5, SEAT_POS=0, REST_USE=96, HELM_USE=96, AIR_BAG=97, EJECTION=8,
                     HARM_EV=8, MAN_COLL=0, V_BODY_TYP=66)
    assert row["road_user"] == "pedestrian" and row["person_role"] == "non_motorist"
    assert row["counterpart"] == "heavy"
    assert (row["protection"], row["airbag"], row["ejection"]) == ("not_applicable",) * 3
    assert row["collision_type"] == "pedestrian_cyclist"


def test_motorcyclist_protection_comes_from_helmet_use():
    assert engineered(V_BODY_TYP=80, REST_USE=20, HELM_USE=17)["protection"] == "no_helmet"
    assert engineered(V_BODY_TYP=80, REST_USE=20, HELM_USE=5)["protection"] == "helmet"


def test_unknown_codes_become_explicit_unknown_or_missing():
    row = engineered(WEATHER=98, LGT_COND=9, AGE=998, SEX=9, V_VSPD_LIM=98, HOUR=99, V_MOD_YEAR=9999,
                     OTHER_BODY_TYP=-1)
    assert row["weather"] == "unknown" and row["light"] == "unknown" and row["age_group"] == "unknown"
    assert row["sex"] == "unknown" and row["counterpart"] == "none"
    assert np.isnan(row["speed_limit"]) and np.isnan(row["hour"]) and np.isnan(row["vehicle_age"])


def test_target_maps_kabco_and_drops_unknown():
    y = target(pd.DataFrame({"INJ_SEV": [0, 1, 2, 3, 4, 5, 6, 9]}))
    assert y.iloc[:5].tolist() == [0, 1, 1, 2, 3]
    assert y.iloc[5:].isna().all()


@pytest.mark.parametrize("change,message", [
    ({"hour": 24}, "between"), ({"hour": 7.5}, "integer"), ({"speed_limit": True}, "finite"),
    ({"speed_limit": float("nan")}, "finite"), ({"road_user": "spaceship"}, "Invalid road_user"),
    ({"sex": None}, "Invalid sex"),
])
def test_validation_rejects_bad_values(change, message):
    with pytest.raises(ValueError, match=message):
        validate_payload({**DEFAULT_SCENARIO, **change})


def test_validation_rejects_missing_and_extra_fields():
    partial = {k: v for k, v in DEFAULT_SCENARIO.items() if k != "airbag"}
    with pytest.raises(ValueError, match="missing"):
        validate_payload(partial)
    with pytest.raises(ValueError, match="extra"):
        validate_payload({**DEFAULT_SCENARIO, "latitude": 51.5})
    with pytest.raises(ValueError):
        validate_payload(["not", "a", "mapping"])


def test_coherence_issues_flag_impossible_combinations():
    assert coherence_issues(DEFAULT_SCENARIO) == []
    pedestrian = {**DEFAULT_SCENARIO, "road_user": "pedestrian", "person_role": "non_motorist",
                  "protection": "not_applicable", "airbag": "not_applicable", "ejection": "not_applicable"}
    assert coherence_issues(pedestrian) == []
    assert "protection does not match road_user" in coherence_issues({**DEFAULT_SCENARIO, "protection": "helmet"})
