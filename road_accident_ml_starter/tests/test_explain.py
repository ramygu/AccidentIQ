import pytest

from explain import GROUPS, risk_drivers
from features import DEFAULT_SCENARIO, FEATURES

REFERENCES = {
    "global": dict(DEFAULT_SCENARIO),
    "by_road_user": {
        "car": dict(DEFAULT_SCENARIO),
        "pedestrian": {**DEFAULT_SCENARIO, "road_user": "pedestrian", "person_role": "non_motorist",
                       "protection": "not_applicable", "airbag": "not_applicable", "ejection": "not_applicable",
                       "collision_type": "pedestrian_cyclist"},
    },
}


def fake_scorer(rows):
    """Severity rises when unbelted, ejected or a pedestrian; fatal is a fixed share."""
    out = []
    for r in rows:
        severe = 0.05 + 0.20 * (r["protection"] == "none") + 0.30 * (r["ejection"] == "ejected") \
            + 0.25 * (r["road_user"] == "pedestrian") + 0.002 * (r["speed_limit"] - 35)
        out.append({"Uninjured": 0.6 - severe / 2, "Minor": 0.4 - severe / 2,
                    "Serious": severe * 0.8, "Fatal": severe * 0.2})
    return out


def drivers_by_group(result):
    return {d["group"]: d for d in result["drivers"]}


def test_unbelted_ejected_driver_attributes_risk_to_protection_and_ejection():
    scenario = {**DEFAULT_SCENARIO, "protection": "none", "ejection": "ejected", "speed_limit": 65}
    result = risk_drivers(scenario, FEATURES, fake_scorer, REFERENCES)
    groups = drivers_by_group(result)
    assert groups["protection"]["effect_severe"] == pytest.approx(0.20)
    assert groups["ejection"]["effect_severe"] == pytest.approx(0.30)
    assert groups["speed"]["effect_severe"] == pytest.approx(0.06)
    # a car driver swapped for the typical car driver keeps their own (unbelted) protection
    assert groups["road_user"]["effect_severe"] == 0.0
    assert result["typical_severe"] == pytest.approx(0.05)
    effects = [abs(d["effect_severe"]) for d in result["drivers"]]
    assert effects == sorted(effects, reverse=True)


def test_pedestrian_counterfactuals_stay_coherent():
    pedestrian = REFERENCES["by_road_user"]["pedestrian"]
    seen = []

    def recording_scorer(rows):
        seen.extend(rows)
        return fake_scorer(rows)

    groups = drivers_by_group(risk_drivers(pedestrian, FEATURES, recording_scorer, REFERENCES))
    for name in ("protection", "airbag", "ejection"):
        assert groups[name]["effect_severe"] == 0.0
    assert groups["road_user"]["effect_severe"] == pytest.approx(0.25)
    assert not any(r["road_user"] == "pedestrian" and r["protection"] == "belt" for r in seen)


def test_every_feature_belongs_to_a_group_and_missing_references_fail():
    grouped = {f for cols in GROUPS.values() for f in cols}
    assert set(FEATURES) <= grouped
    with pytest.raises(ValueError):
        risk_drivers(DEFAULT_SCENARIO, FEATURES, fake_scorer, {"global": {}})
