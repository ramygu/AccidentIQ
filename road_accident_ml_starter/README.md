# CRSS Hybrid: US crash injury-severity model

The ML engine behind the AccidentIQ macOS app. It predicts the injury severity of **one person
involved in a police-reported US crash**: `Uninjured` (KABCO O), `Minor` (C + B), `Serious` (A)
or `Fatal` (K). It does not predict whether a crash happens.

## Data
NHTSA Crash Report Sampling System (CRSS) 2019–2024, downloaded from
`https://static.nhtsa.gov/nhtsa/downloads/CRSS/<year>/CRSS<year>CSV.zip` into `data/crss/raw/<year>/`.
`crss_etl.py` joins `accident` + `vehicle` + `person` on `CASENUM` (pedestrians and cyclists use the
vehicle that struck them) into `data/crss/crss_persons.parquet` (781,828 people).

## Leakage-free inputs (24)
`features.py` maps raw codes to readable categories: US region (CRSS does not publish the state),
urban/rural, hour, day, light, weather, surface, speed limit, alignment, junction, trafficway,
road user, other party, manner of collision, impact point, rollover, vehicles involved, vehicle age,
seat/role, age group, sex, restraint/helmet, airbag and ejection. Every input is known at the scene
before any medical assessment. Excluded on purpose (see `EXCLUDED_FIELDS`): injury aggregates,
hospital transport, CRSS sampling strata and weights (defined by severity), NHTSA `*_IM` imputations
(which condition on severity), most-harmful event, towing/damage, alcohol/drug test results and
police judgements recorded in more depth after severe crashes.

## Model
* **PyTorch Tabular ResNet** (`tabular_nn.py`): entity embeddings, quantile-normal numerics with
  missing flags, 4 residual blocks (LayerNorm → Linear → SiLU → Dropout), AdamW, OneCycleLR,
  top-3 checkpoint averaging; trains on Apple Silicon (MPS) or CPU.
* **CatBoost** trees on the same features (self-contained wheel, so the app needs no Homebrew libomp).
* **Hybrid**: weighted geometric blend of the two members, then per-class temperature calibration (`calibration.py`).

## Protocol (`train_hybrid.py`)
Train 2019–2022 → early stopping and blend weight on 2023 Jan–Jun → temperature and decision thresholds
on 2023 Jul–Dec → **2024 scored once per model version** through `inference.ModelBundle` after every artifact is hashed.
`plan.json` records the gates before training.

## Verified on 2024: CRSS Hybrid 2.0 (121,431 people)
| Task | Result | Majority baseline |
| --- | --- | --- |
| Selective injury triage (decides 56.4% of people) | **92.6% accuracy**, balanced 85.9%, precision 94.4%, F1 0.825 | 76.3% |
| Severe (K+A) vs minor, all cases | **94.1% accuracy**, ROC-AUC 0.904, PR-AUC 0.471 | 93.5% |
| 4-class, all cases | 77.3% accuracy, macro-F1 0.458, log loss 0.551 (prior 0.806), ECE 0.007 | 69.1% |
| Fatal vs rest | ROC-AUC 0.958, PR-AUC 0.290 | — |

The 90%+ accuracy is honest only as stated: on the cases the triage decides, where guessing the
majority class would score 76.3%. Severe-vs-minor accuracy is barely above its baseline because
serious and fatal injuries are rare, so ROC-AUC, PR-AUC and F1 are the informative numbers there.

## Commands
```bash
.venv/bin/python crss_etl.py                       # raw CSVs -> parquet
.venv/bin/python train_hybrid.py --activate        # train, verify, select bundle
.venv/bin/python -m pytest tests -q                # unit + sidecar integration tests
```
The app copies the bundle selected in `active_model.json` with `RoadRiskAtlas/tools/bundle_ml.py`
and serves it through `ml_server.py` (`/health`, `/meta`, `/predict`, `/profile`).
