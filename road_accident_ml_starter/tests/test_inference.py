"""Integration tests against the trained, active bundle."""
import json
import shutil

import numpy as np
import pytest

from inference import ModelBundle, ModelBundleError, load_bundle


def test_bundle_loads_with_expected_schema(bundle):
    assert bundle.classes.tolist() == ["Uninjured", "Minor", "Serious", "Fatal"]
    assert len(bundle.features) == 24 and bundle.calibrated
    assert bundle.meta["model_type"] == "hybrid_tabular_resnet_catboost"
    assert 0 <= bundle.network_weight <= 1 and bundle.temperature > 0


def test_prediction_is_a_calibrated_distribution_with_a_consistent_decision(bundle, scenario):
    result = bundle.predict(scenario)
    probs = result["class_probabilities"]
    assert sum(probs.values()) == pytest.approx(1.0, abs=1e-9)
    assert all(0 <= v <= 1 for v in probs.values())
    decision = result["decision"]
    assert decision["p_injury"] == pytest.approx(1 - probs["Uninjured"])
    assert decision["p_severe"] == pytest.approx(probs["Serious"] + probs["Fatal"])
    low, high = decision["band"]
    expected = "injured" if decision["p_injury"] >= high else "uninjured" if decision["p_injury"] <= low else "uncertain"
    assert decision["triage"] == expected
    assert result["severity"] == max(probs, key=probs.get)


def test_batch_and_single_predictions_agree(bundle, scenario):
    rows = [scenario, {**scenario, "speed_limit": 65}, {**scenario, "protection": "none"}]
    batch = bundle.predict_many(rows)
    for row, out in zip(rows, batch):
        assert out["class_probabilities"] == pytest.approx(bundle.predict(row)["class_probabilities"])


def test_model_reacts_to_physics_in_the_expected_direction(bundle, scenario):
    def severe(**change):
        return bundle.predict({**scenario, **change})["decision"]["p_severe"]

    base = severe()
    assert severe(protection="none") > base
    assert severe(ejection="ejected") > base
    pedestrian = dict(road_user="pedestrian", person_role="non_motorist", protection="not_applicable",
                      airbag="not_applicable", ejection="not_applicable", collision_type="pedestrian_cyclist")
    assert severe(**pedestrian) > 2 * base


def test_invalid_inputs_raise_value_error(bundle, scenario):
    with pytest.raises(ValueError):
        bundle.predict({**scenario, "road_user": "hovercraft"})
    with pytest.raises(ValueError):
        bundle.predict({**scenario, "speed_limit": 300})
    with pytest.raises(ValueError):
        bundle.predict({k: v for k, v in scenario.items() if k != "hour"})


def test_verification_matches_the_served_files(bundle):
    report = bundle.verified_evaluation()
    assert report is not None and report["test_year"] == 2024
    assert report["gates"]["passed"] is True
    tri = report["selective_triage"]
    assert tri["accuracy_decided"] >= 0.90 and tri["accuracy_decided"] > tri["majority_baseline_decided"]


@pytest.mark.parametrize("victim", ["probability_calibration.json", "trees.cbm", "network.pt"])
def test_tampered_artifacts_are_refused(bundle_dir, tmp_path, victim):
    copy = tmp_path / "bundle"
    shutil.copytree(bundle_dir, copy)
    if victim.endswith(".json"):
        data = json.loads((copy / victim).read_text())
        data["temperature"] = data["temperature"] * 1.5
        (copy / victim).write_text(json.dumps(data))
    else:
        with (copy / victim).open("ab") as handle:
            handle.write(b"\0")
    with pytest.raises(ModelBundleError, match="hash"):
        ModelBundle(copy)


def test_verification_is_refused_for_a_different_bundle(bundle_dir, tmp_path):
    copy = tmp_path / "bundle"
    shutil.copytree(bundle_dir, copy)
    report = json.loads((copy / "verification.json").read_text())
    report["frozen_files"]["trees.cbm"] = "0" * 64
    (copy / "verification.json").write_text(json.dumps(report))
    with pytest.raises(ModelBundleError):
        load_bundle(copy).verified_evaluation()


def test_member_probabilities_are_both_valid(bundle, scenario):
    frame = bundle.prepare(scenario)
    p_net, p_tree = bundle.member_probabilities(frame)
    for p in (p_net, p_tree):
        assert p.shape == (1, 4) and np.allclose(p.sum(axis=1), 1)
