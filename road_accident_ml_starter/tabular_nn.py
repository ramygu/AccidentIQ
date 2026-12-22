"""PyTorch tabular ResNet with entity embeddings for the CRSS severity model.

* Categorical inputs -> learned ``nn.Embedding`` tables (index 0 is reserved for an
  unseen level, so a new code never crashes inference).
* Numeric inputs -> quantile-normal transform fitted on the training years only, plus a
  missing-value indicator per column. The transform is stored as plain JSON (no pickles).
* Body: linear stem -> residual blocks (LayerNorm -> Linear -> SiLU -> Dropout -> Linear,
  added back to the stream) -> LayerNorm -> SiLU -> linear class head.
* Training: AdamW (decoupled weight decay), CosineAnnealingLR, early stopping on the
  validation loss with the best weights restored. Runs on Apple Silicon (MPS) or CPU.
"""
from __future__ import annotations

import copy
import math
import time
from collections.abc import Callable, Mapping, Sequence
from dataclasses import asdict, dataclass

import numpy as np
import pandas as pd
import torch
from scipy.special import ndtri
from torch import nn

QUANTILE_CLIP = 1e-4


# --- Preprocessing ----------------------------------------------------------------------
@dataclass(frozen=True)
class TabularPreprocessor:
    categorical: tuple[str, ...]
    vocab: Mapping[str, tuple[str, ...]]
    numeric: tuple[str, ...]
    quantile_values: Mapping[str, tuple[float, ...]]
    quantile_probs: Mapping[str, tuple[float, ...]]
    medians: Mapping[str, float]

    @classmethod
    def fit(cls, frame: pd.DataFrame, categorical: Sequence[str], numeric: Sequence[str],
            options: Mapping[str, Sequence[str]], n_quantiles: int = 256) -> "TabularPreprocessor":
        values, probs, medians = {}, {}, {}
        grid = np.linspace(0, 1, n_quantiles)
        for name in numeric:
            column = frame[name].to_numpy(dtype=float)
            column = column[np.isfinite(column)]
            if column.size == 0:
                raise ValueError(f"{name}: no observed values to fit")
            q = np.quantile(column, grid)
            # Collapse ties (discrete inputs such as hour) to their mean rank so the
            # interpolation is strictly increasing.
            unique, inverse = np.unique(q, return_inverse=True)
            mean_prob = np.bincount(inverse, weights=grid) / np.bincount(inverse)
            values[name] = tuple(float(v) for v in unique)
            probs[name] = tuple(float(p) for p in mean_prob)
            medians[name] = float(np.median(column))
        return cls(tuple(categorical), {c: tuple(options[c]) for c in categorical}, tuple(numeric),
                   values, probs, medians)

    @property
    def cardinalities(self) -> list[int]:
        return [len(self.vocab[c]) for c in self.categorical]

    @property
    def numeric_width(self) -> int:
        return 2 * len(self.numeric)

    def transform(self, frame: pd.DataFrame) -> tuple[np.ndarray, np.ndarray]:
        cat = np.zeros((len(frame), len(self.categorical)), dtype=np.int64)
        for j, name in enumerate(self.categorical):
            index = {code: i + 1 for i, code in enumerate(self.vocab[name])}
            cat[:, j] = frame[name].astype(str).map(index).fillna(0).to_numpy(dtype=np.int64)
        num = np.zeros((len(frame), self.numeric_width), dtype=np.float32)
        for j, name in enumerate(self.numeric):
            raw = frame[name].to_numpy(dtype=float)
            missing = ~np.isfinite(raw)
            filled = np.where(missing, self.medians[name], raw)
            xp, fp = np.asarray(self.quantile_values[name]), np.asarray(self.quantile_probs[name])
            u = np.interp(filled, xp, fp) if len(xp) > 1 else np.full_like(filled, 0.5)
            num[:, 2 * j] = ndtri(np.clip(u, QUANTILE_CLIP, 1 - QUANTILE_CLIP))
            num[:, 2 * j + 1] = missing.astype(np.float32)
        return cat, num

    def to_dict(self) -> dict:
        return {
            "categorical": list(self.categorical),
            "vocab": {k: list(v) for k, v in self.vocab.items()},
            "numeric": list(self.numeric),
            "quantile_values": {k: list(v) for k, v in self.quantile_values.items()},
            "quantile_probs": {k: list(v) for k, v in self.quantile_probs.items()},
            "medians": dict(self.medians),
        }

    @classmethod
    def from_dict(cls, data: Mapping) -> "TabularPreprocessor":
        numeric = tuple(data["numeric"])
        for name in numeric:
            xp, fp = data["quantile_values"][name], data["quantile_probs"][name]
            if len(xp) != len(fp) or not len(xp) or np.any(np.diff(xp) <= 0):
                raise ValueError(f"Invalid quantile transform for {name}")
        return cls(tuple(data["categorical"]), {k: tuple(v) for k, v in data["vocab"].items()}, numeric,
                   {k: tuple(map(float, v)) for k, v in data["quantile_values"].items()},
                   {k: tuple(map(float, v)) for k, v in data["quantile_probs"].items()},
                   {k: float(v) for k, v in data["medians"].items()})


# --- Network ----------------------------------------------------------------------------
def embedding_dim(cardinality: int) -> int:
    return max(4, min(16, round(1.6 * (cardinality + 1) ** 0.56)))


@dataclass(frozen=True)
class NetworkConfig:
    cardinalities: tuple[int, ...]
    numeric_width: int
    n_classes: int
    d_model: int = 192
    n_blocks: int = 4
    hidden_factor: int = 2
    dropout: float = 0.15
    embedding_dropout: float = 0.05

    def to_dict(self) -> dict:
        return {**asdict(self), "cardinalities": list(self.cardinalities)}

    @classmethod
    def from_dict(cls, data: Mapping) -> "NetworkConfig":
        return cls(**{**data, "cardinalities": tuple(data["cardinalities"])})


class ResidualBlock(nn.Module):
    def __init__(self, width: int, hidden: int, dropout: float):
        super().__init__()
        self.norm = nn.LayerNorm(width)
        self.fc1 = nn.Linear(width, hidden)
        self.act = nn.SiLU()
        self.drop1 = nn.Dropout(dropout)
        self.fc2 = nn.Linear(hidden, width)
        self.drop2 = nn.Dropout(dropout)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return x + self.drop2(self.fc2(self.drop1(self.act(self.fc1(self.norm(x))))))


class TabularResNet(nn.Module):
    def __init__(self, config: NetworkConfig):
        super().__init__()
        self.config = config
        self.embeddings = nn.ModuleList(
            nn.Embedding(card + 1, embedding_dim(card)) for card in config.cardinalities)
        width_in = sum(embedding_dim(c) for c in config.cardinalities) + config.numeric_width
        self.embedding_dropout = nn.Dropout(config.embedding_dropout)
        self.stem = nn.Linear(width_in, config.d_model)
        self.blocks = nn.Sequential(*[
            ResidualBlock(config.d_model, config.d_model * config.hidden_factor, config.dropout)
            for _ in range(config.n_blocks)])
        self.head = nn.Sequential(nn.LayerNorm(config.d_model), nn.SiLU(), nn.Linear(config.d_model, config.n_classes))

    def forward(self, cat: torch.Tensor, num: torch.Tensor) -> torch.Tensor:
        parts = [emb(cat[:, i]) for i, emb in enumerate(self.embeddings)]
        x = self.embedding_dropout(torch.cat(parts + [num], dim=1))
        return self.head(self.blocks(self.stem(x)))


# --- Training ---------------------------------------------------------------------------
@dataclass(frozen=True)
class TrainConfig:
    learning_rate: float = 2e-3
    weight_decay: float = 3e-4
    batch_size: int = 1024
    max_epochs: int = 20
    patience: int = 6
    seed: int = 42
    top_k_avg: int = 3
    grad_clip: float = 2.0
    scheduler: str = "onecycle"


def best_device() -> torch.device:
    return torch.device("mps") if torch.backends.mps.is_available() else torch.device("cpu")


def _batches(n: int, size: int, generator: torch.Generator | None):
    order = torch.randperm(n, generator=generator) if generator is not None else torch.arange(n)
    for start in range(0, n, size):
        yield order[start:start + size]


def _average_states(states: Sequence[Mapping[str, torch.Tensor]]) -> dict[str, torch.Tensor]:
    if len(states) == 1:
        return {k: v.clone() for k, v in states[0].items()}
    return {k: sum(s[k].float() for s in states) / len(states) for k in states[0]}


def train_network(train: tuple[np.ndarray, np.ndarray, np.ndarray],
                  valid: tuple[np.ndarray, np.ndarray, np.ndarray],
                  config: NetworkConfig, train_config: TrainConfig = TrainConfig(),
                  device: torch.device | None = None,
                  log: Callable[[str], None] = print) -> tuple[TabularResNet, list[dict]]:
    """Fit on ``train`` (cat, num, y); early-stop and optionally average top-k checkpoints on ``valid``."""
    torch.manual_seed(train_config.seed)
    np.random.seed(train_config.seed)
    device = device or best_device()
    model = TabularResNet(config).to(device)
    optimizer = torch.optim.AdamW(model.parameters(), lr=train_config.learning_rate,
                                  weight_decay=train_config.weight_decay)
    steps_per_epoch = max(1, math.ceil(len(train[2]) / train_config.batch_size))
    use_onecycle = train_config.scheduler == "onecycle" and train_config.max_epochs >= 4
    if use_onecycle:
        scheduler = torch.optim.lr_scheduler.OneCycleLR(
            optimizer, max_lr=train_config.learning_rate, epochs=train_config.max_epochs,
            steps_per_epoch=steps_per_epoch, pct_start=0.08, div_factor=10.0, final_div_factor=100.0)
    else:
        scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=train_config.max_epochs)
    loss_fn = nn.CrossEntropyLoss()
    tensors = [torch.as_tensor(a) for a in train]
    generator = torch.Generator().manual_seed(train_config.seed)

    top_k = max(1, min(train_config.top_k_avg, train_config.max_epochs))
    best_loss, stale, history = math.inf, 0, []
    top_states: list[tuple[float, dict[str, torch.Tensor]]] = []
    for epoch in range(1, train_config.max_epochs + 1):
        started = time.time()
        model.train()
        total, count = 0.0, 0
        for idx in _batches(len(tensors[2]), train_config.batch_size, generator):
            cat, num, y = (t[idx].to(device) for t in tensors)
            optimizer.zero_grad(set_to_none=True)
            loss = loss_fn(model(cat, num), y)
            loss.backward()
            if train_config.grad_clip > 0:
                nn.utils.clip_grad_norm_(model.parameters(), train_config.grad_clip)
            optimizer.step()
            if use_onecycle:
                scheduler.step()
            total += float(loss.detach()) * len(idx)
            count += len(idx)
        if not use_onecycle:
            scheduler.step()
        valid_loss = log_loss_from_logits(predict_logits(model, valid[0], valid[1], device=device), valid[2])
        history.append({"epoch": epoch, "train_loss": total / count, "valid_loss": valid_loss,
                        "lr": optimizer.param_groups[0]["lr"], "seconds": round(time.time() - started, 1)})
        log(f"  epoch {epoch:02d} train={total / count:.5f} valid={valid_loss:.5f} ({history[-1]['seconds']}s)")
        if math.isfinite(valid_loss) and (len(top_states) < top_k or valid_loss < top_states[-1][0]):
            snapshot = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}
            top_states.append((valid_loss, snapshot))
            top_states.sort(key=lambda item: item[0])
            top_states = top_states[:top_k]
        if valid_loss < best_loss - 1e-5:
            best_loss, stale = valid_loss, 0
        else:
            stale += 1
            if not use_onecycle and stale >= train_config.patience:
                log(f"  early stop at epoch {epoch}; best valid loss {best_loss:.5f}")
                break
            if use_onecycle and epoch >= int(train_config.max_epochs * 0.65) and stale >= train_config.patience:
                log(f"  early stop at epoch {epoch}; best valid loss {best_loss:.5f}")
                break
    if not top_states:
        raise RuntimeError("Network training produced no finite validation loss")
    chosen_state = top_states[0][1]
    if len(top_states) > 1:
        avg_state = _average_states([s for _, s in top_states])
        model.load_state_dict(avg_state)
        avg_loss = log_loss_from_logits(predict_logits(model, valid[0], valid[1], device=device), valid[2])
        if avg_loss < top_states[0][0]:
            log(f"  top-{len(top_states)} checkpoint average improved valid loss {top_states[0][0]:.5f} -> {avg_loss:.5f}")
            chosen_state = avg_state
    model.load_state_dict(chosen_state)
    return model.to("cpu").eval(), history


@torch.no_grad()
def predict_logits(model: TabularResNet, cat: np.ndarray, num: np.ndarray,
                   device: torch.device | str = "cpu", batch_size: int = 8192) -> np.ndarray:
    was_training = model.training
    model.eval()
    model_device = next(model.parameters()).device
    if model_device != torch.device(device):
        model = model.to(device)
    out = []
    for start in range(0, len(cat), batch_size):
        c = torch.as_tensor(cat[start:start + batch_size], device=device)
        n = torch.as_tensor(num[start:start + batch_size], device=device)
        out.append(model(c, n).float().cpu().numpy())
    if was_training:
        model.train()
    return np.concatenate(out) if out else np.zeros((0, model.config.n_classes), dtype=np.float32)


def log_loss_from_logits(logits: np.ndarray, y: np.ndarray) -> float:
    z = logits - logits.max(axis=1, keepdims=True)
    log_p = z - np.log(np.exp(z).sum(axis=1, keepdims=True))
    return float(-log_p[np.arange(len(y)), y].mean())


def load_network(state_path, config: NetworkConfig) -> TabularResNet:
    model = TabularResNet(config)
    state = torch.load(state_path, map_location="cpu", weights_only=True)
    model.load_state_dict(state)
    return model.eval()
