"""Per-prediction risk drivers for the CRSS hybrid severity model.

For each group of related inputs the scenario is re-scored with that group set back to a
*typical recorded crash* while every other input is kept:

    effect(group) = P(scenario) - P(scenario with group = typical)

Positive effects mean the group makes a severe (or fatal) outcome more likely than in a
typical crash. References stay physically coherent: every group except ``road_user`` is
reset to what is typical *for the same kind of road user* (a pedestrian is never given a
seat belt), while ``road_user`` swaps the whole person/protection block for the most common
road user overall (a belted car driver). Effects are one-at-a-time and not additive; they
describe what the model reacts to, not causal effects.
"""
from __future__ import annotations

from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass

import numpy as np

from features import road_user_kind

SEVERE = ("Serious", "Fatal")

GROUPS: dict[str, tuple[str, ...]] = {
    "road_user": ("road_user", "person_role", "protection", "airbag", "ejection"),
    "protection": ("protection",),
    "airbag": ("airbag",),
    "ejection": ("ejection",),
    "rollover": ("rollover",),
    "collision": ("collision_type", "impact_point", "counterpart", "vehicles_involved"),
    "speed": ("speed_limit",),
    "time": ("hour", "day_of_week"),
    "light": ("light",),
    "weather": ("weather", "surface"),
    "road": ("alignment", "trafficway", "junction"),
    "area": ("region", "urbanicity"),
    "person": ("age_group", "sex"),
    "vehicle_age": ("vehicle_age",),
}
PROTECTION_FIELDS = ("protection", "airbag", "ejection")


@dataclass(frozen=True)
class Driver:
    group: str
    features: tuple[str, ...]
    effect_severe: float
    effect_fatal: float

    def as_dict(self) -> dict:
        return {"group": self.group, "features": list(self.features),
                "effect_severe": self.effect_severe, "effect_fatal": self.effect_fatal}


def active_groups(features: Sequence[str]) -> list[tuple[str, tuple[str, ...]]]:
    present = set(features)
    return [(name, tuple(f for f in cols if f in present))
            for name, cols in GROUPS.items() if any(f in present for f in cols)]


def counterfactual_overrides(group: str, cols: Sequence[str], scenario: Mapping[str, object],
                             references: Mapping) -> dict:
    """Feature values that replace the scenario's for this group's counterfactual."""
    overall = references["global"]
    if group == "road_user":
        overrides = {f: overall[f] for f in cols if f in ("road_user", "person_role")}
        # Protection only resets when the swap would make it impossible (a belted pedestrian).
        if road_user_kind(scenario.get("road_user")) != road_user_kind(overall["road_user"]):
            overrides.update({f: overall[f] for f in cols if f in PROTECTION_FIELDS})
        return overrides
    by_user = references.get("by_road_user", {}).get(str(scenario.get("road_user"))) or overall
    return {f: by_user[f] for f in cols}


def _severe(probabilities: Mapping[str, float]) -> float:
    return float(sum(probabilities[c] for c in SEVERE))


def _same(a: object, b: object) -> bool:
    try:
        return bool(np.isclose(float(a), float(b)))
    except (TypeError, ValueError):
        return str(a) == str(b)


def risk_drivers(payload: Mapping[str, object], features: Sequence[str],
                 predict_probabilities: Callable[[list[dict]], list[Mapping[str, float]]],
                 references: Mapping) -> dict:
    """Score the scenario, the typical crash and one counterfactual per group in one batch."""
    if not references or "global" not in references:
        raise ValueError("Model metadata has no reference_inputs")
    missing = [f for f in features if f not in references["global"]]
    if missing:
        raise ValueError(f"No reference value for features: {missing}")
    scenario = {f: payload[f] for f in features}
    typical = {f: references["global"][f] for f in features}
    groups = active_groups(features)
    counterfactuals, unchanged = [], []
    for name, cols in groups:
        overrides = counterfactual_overrides(name, cols, scenario, references)
        unchanged.append(all(_same(scenario[f], v) for f, v in overrides.items()))
        counterfactuals.append({**scenario, **overrides})
    rows = [scenario, typical] + counterfactuals
    probabilities = predict_probabilities(rows)
    if len(probabilities) != len(rows):
        raise ValueError("Scorer returned the wrong number of rows")
    current, baseline = probabilities[0], probabilities[1]
    drivers = []
    for (name, cols), same, counterfactual in zip(groups, unchanged, probabilities[2:]):
        drivers.append(Driver(
            group=name,
            features=cols,
            effect_severe=0.0 if same else _severe(current) - _severe(counterfactual),
            effect_fatal=0.0 if same else float(current["Fatal"] - counterfactual["Fatal"]),
        ))
    drivers.sort(key=lambda d: abs(d.effect_severe), reverse=True)
    return {
        "method": "one_at_a_time_counterfactual",
        "reference": "typical_recorded_crash",
        "typical_severe": _severe(baseline),
        "typical_fatal": float(baseline["Fatal"]),
        "drivers": [d.as_dict() for d in drivers],
    }
