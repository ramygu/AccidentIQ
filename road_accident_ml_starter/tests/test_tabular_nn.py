import numpy as np
import pandas as pd
import torch

from tabular_nn import (NetworkConfig, TabularPreprocessor, TrainConfig, load_network, predict_logits,
                        train_network)

OPTIONS = {"colour": ("red", "blue", "unknown")}


def toy_frame(n=4_000, seed=0):
    rng = np.random.default_rng(seed)
    colour = rng.choice(["red", "blue"], size=n)
    speed = rng.uniform(10, 80, size=n)
    speed[rng.uniform(size=n) < 0.05] = np.nan
    logit = (colour == "red") * 2.0 + np.nan_to_num(speed, nan=40) / 20 - 3
    y = (rng.uniform(size=n) < 1 / (1 + np.exp(-logit))).astype(np.int64)
    return pd.DataFrame({"colour": colour, "speed": speed}), y


def test_preprocessor_handles_unseen_levels_missing_values_and_round_trips():
    frame, _ = toy_frame()
    pre = TabularPreprocessor.fit(frame, ["colour"], ["speed"], OPTIONS)
    cat, num = pre.transform(pd.DataFrame({"colour": ["red", "green"], "speed": [30.0, np.nan]}))
    assert cat[:, 0].tolist() == [1, 0]  # unseen "green" -> reserved index 0
    assert num.shape == (2, 2) and num[1, 1] == 1.0 and num[0, 1] == 0.0
    again = TabularPreprocessor.from_dict(pre.to_dict())
    assert np.array_equal(again.transform(frame)[1], pre.transform(frame)[1])


def test_discrete_numeric_ties_are_collapsed():
    frame = pd.DataFrame({"colour": ["red"] * 100, "hour": np.repeat(np.arange(4), 25).astype(float)})
    pre = TabularPreprocessor.fit(frame, ["colour"], ["hour"], OPTIONS)
    assert np.all(np.diff(pre.quantile_values["hour"]) > 0)


def test_network_learns_and_reloads_identically(tmp_path):
    frame, y = toy_frame()
    pre = TabularPreprocessor.fit(frame, ["colour"], ["speed"], OPTIONS)
    cat, num = pre.transform(frame)
    config = NetworkConfig(cardinalities=tuple(pre.cardinalities), numeric_width=pre.numeric_width, n_classes=2,
                           d_model=32, n_blocks=2)
    model, history = train_network((cat[:3000], num[:3000], y[:3000]), (cat[3000:], num[3000:], y[3000:]),
                                   config, TrainConfig(max_epochs=6, patience=3, batch_size=256),
                                   device=torch.device("cpu"), log=lambda _: None)
    assert history[-1]["valid_loss"] < history[0]["valid_loss"] + 1e-6
    assert min(h["valid_loss"] for h in history) < 0.6
    torch.save(model.state_dict(), tmp_path / "net.pt")
    reloaded = load_network(tmp_path / "net.pt", NetworkConfig.from_dict(config.to_dict()))
    assert np.allclose(predict_logits(model, cat[:50], num[:50]), predict_logits(reloaded, cat[:50], num[:50]))
