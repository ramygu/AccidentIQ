# Comprehensive AI Engineering Project Report
## **AccidentIQ (Road Risk Atlas)** — Hybrid AI System for Traffic Crash Injury Severity Prediction, On-Device Crash Video Analysis, and Global Road Safety Analytics

**Date:** December 2026  
**Verified Active Model:** `CRSS Hybrid 2.0` (PyTorch Tabular ResNet + CatBoost GBDT, Vector-Temperature Calibrated)  
**Platform:** Native macOS Desktop Application (SwiftUI + SceneKit + Apple Vision + Liquid Glass) with Local Python ML Sidecar  

---

## Executive Summary

**AccidentIQ** is an end-to-end Artificial Intelligence Engineering system that unites **hybrid tabular machine learning** (Deep Learning + Gradient-Boosted Decision Trees), **on-device computer vision** (optical flow impact detection, scene classification, and OCR), and **interactive 3D/2D global road-safety visualization** inside a bilingual (Arabic RTL / English LTR) native macOS desktop application running 100% locally with zero cloud dependency.

The core predictive model (`CRSS Hybrid 2.0`) is trained on **752,334 person records** across **318,965 police-reported crashes** from the official US **NHTSA Crash Report Sampling System (CRSS, 2019–2024)** using a strict leakage-free chronological split, frozen with **SHA-256** integrity hashes, and evaluated **exactly once** on the untouched **2024 test year** (**121,431 persons**). On 2024 test data, the system achieves **92.64% selective injury triage accuracy** at **56.36% coverage** (**+16.32 percentage points** above the majority baseline), **0.9042 ROC-AUC** for serious-or-fatal injuries (**0.9325** survey-weighted) and **0.9585 ROC-AUC** for fatal injuries, with near-ideal calibration (**Top-Label ECE = 0.0065**) and median inference latency of **4.13 ms** (single prediction) and **9.29 ms** (including 14-group counterfactual risk drivers).

---

## 1. Problem Definition

### 1.1 Real-World Problem
Road traffic collisions remain a leading global public-health crisis, claiming over one million lives annually according to the World Health Organization (WHO). Once a crash occurs, injury severity varies dramatically—from uninjured to fatal—driven by nonlinear interactions across road-user vulnerability (pedestrians, motorcyclists, passenger-car occupants, heavy trucks), occupant protection (seat belts, helmets, airbags, ejection), crash geometry (collision type, impact point, rollover, partner vehicle mass), speed limit, lighting, weather, and demographics.

Safety engineers, public-health researchers, and emergency planners face three practical challenges:
1. **Uncalibrated and Leaky Severity Models:** Conventional classifiers frequently rely on hard accuracy under severe class imbalance (~1% fatalities) or accidentally suffer from **target leakage** by feeding post-outcome variables (such as hospital transport or vehicle towing) as predictors.
2. **Disconnect Between Video Footage and Statistical Risk Estimation:** Real-world dashcam and CCTV crash clips are abundant, yet few local tools can automatically localize the impact frame, extract scene cues on-device, and translate those readings into calibrated injury-severity probabilities.
3. **Fragmented Analytical Views:** Global multi-decade mortality trends (WHO country data) and person-level severity modeling are rarely unified into a transparent, accessible analytical workspace.

### 1.2 Precise Scientific Scope
> **Exact Problem Formulation:**  
> Given 24 pre-outcome road, environmental, vehicle, crash-geometry, and person/protection inputs, the AI model estimates the **calibrated 4-class injury-severity probability distribution** (`Uninjured`, `Minor`, `Serious`, `Fatal`) for **one person conditional on a police-reported crash**.  
> **The system explicitly does not predict the probability that a crash will occur** (which requires traffic-exposure denominators such as vehicle-miles traveled not present in crash-only records).

### 1.3 Project Objectives
1. Engineer a **leakage-free, chronologically validated Hybrid AI Model** combining a PyTorch Tabular ResNet with CatBoost decision trees.
2. Deliver **calibrated probabilities** and **responsible uncertainty handling** via **Selective Injury Triage** (deciding `injured` vs. `uninjured` only outside an abstention band to guarantee ≥90% accuracy on decided cases, alongside a dedicated severe-injury alert).
3. Provide **real-time, physically coherent explainability** via 14-group one-at-a-time counterfactual risk drivers and sensitivity profiles.
4. Build an **on-device Apple Vision crash-video analysis pipeline** (optical flow, impact detection, scene classification, overlay OCR) integrated directly with the tabular ML predictor and full per-feature provenance tracking.
5. Deploy the entire system in a polished, bilingual (**Arabic RTL & English LTR**) **native macOS Liquid Glass desktop application (`AccidentIQ`)** with cryptographic artifact integrity and self-provisioning local inference.

---

## 2. System Architecture

### 2.1 End-to-End Block Diagram

```mermaid
flowchart TD
    subgraph S1["1. Data Sources & Offline ETL"]
        D1["NHTSA CRSS 2019–2024 (accident + vehicle + person CSVs)"]
        D2["WHO GHO (RS_198) + World Bank + Natural Earth"]
        D3["Crash Video Clips (19 Public-Domain + User Clips)"]
        ETL["crss_etl.py + features.py — CASENUM Join, Anti-Leakage Filter, 24 Features"]
        D1 --> ETL
    end

    subgraph S2["2. Preprocessing & Chronological Splits"]
        SP["Strict Temporal Split (752,334 persons) — Train: 513,363 | Valid A: 56,869 | Valid B: 60,671 | Test 2024: 121,431"]
        PRE1["TabularPreprocessor (JSON) — 256-Quantile Normal Transform + Missing Indicators"]
        PRE2["CatBoost Native Encoding (21 Categorical + 3 Numeric Features)"]
        ETL --> SP
        SP --> PRE1
        SP --> PRE2
    end

    subgraph S3["3. Hybrid AI Model & Post-Hoc Calibration"]
        NN["PyTorch Tabular ResNet — Entity Embeddings + 4 Residual Blocks (615,049 Params)"]
        CB["CatBoost MultiClass GBDT — Depth=8, 1,024 Trees, L2=8.0"]
        BL["Weighted Geometric Blend (Valid A) — 0.45 ResNet + 0.55 CatBoost"]
        CAL["Vector Temperature Calibration (Valid B) — T=0.9910 + Class Scale & Bias"]
        POL["Selective Triage & Alert Policy (Valid B) — Abstain 0.17..0.81, Severe Alert >= 0.25"]
        PRE1 --> NN
        PRE2 --> CB
        NN --> BL
        CB --> BL
        BL --> CAL
        CAL --> POL
    end

    subgraph S4["4. Freezing & Once-Only Verification"]
        HASH["Frozen Artifact Bundle + SHA-256 (network.pt + trees.cbm + JSONs)"]
        EVAL["Single Scoring Pass on Test 2024 (121,431) — All 7 Release Gates PASSED"]
        POL --> HASH --> EVAL
    end

    subgraph S5["5. Local Inference Sidecar & On-Device Vision"]
        SRV["ml_server.py (127.0.0.1) — /health, /meta, /predict, /predict_batch, /profile + 14 Drivers"]
        CV["VideoAnalyzer + VideoInference (Apple Vision) — Optical Flow + Scene + OCR + Impact Detector"]
        HASH --> SRV
        D3 --> CV
        CV -->|"24 Inferred / Editable Inputs"| SRV
    end

    subgraph S6["6. Native macOS Desktop App (AccidentIQ — Liquid Glass)"]
        UI["SwiftUI + SceneKit + Swift Charts + AVFoundation — 6 Interactive Screens (AR RTL / EN LTR)"]
        D2 -->|"world_stats.json + world_geo.json"| UI
        ETL -->|"us_stats.json (Survey-Weighted)"| UI
        SRV <-->|"Local Loopback HTTP JSON (4–9 ms)"| UI
        CV --> UI
    end
```

### 2.2 Runtime Interaction Sequence

```mermaid
sequenceDiagram
    participant User as User (macOS)
    participant App as AccidentIQ (SwiftUI + MLEngine)
    participant Vision as Apple Vision (VideoAnalyzer)
    participant Sidecar as ml_server.py (127.0.0.1)
    participant Bundle as ModelBundle (PyTorch + CatBoost)

    App->>Sidecar: Launch local sidecar (auto-discovered/provisioned venv)
    Sidecar->>Bundle: SHA-256 integrity check + load weights + self-test
    Sidecar-->>App: Emit PORT=<ephemeral> over stdout
    App->>Sidecar: GET /meta (schema, 2024 verified metrics, importances)
    Sidecar-->>App: JSON Metadata

    alt Scenario Severity Prediction
        User->>App: Select preset or adjust inputs
        App->>Sidecar: POST /predict + POST /profile
        Sidecar->>Bundle: Calibrated probabilities + 14 risk drivers + sweep
        Sidecar-->>App: 4-class probs + triage + drivers (~9.3 ms)
        App-->>User: Update arc gauge, bars, drivers, and profile chart
    else Crash Video Analysis
        User->>App: Select bundled clip or drop local video file
        App->>Vision: Optical flow + scene classification + OCR
        Vision-->>App: Motion curve + impact timestamp + 3 stills + extracted inputs
        App->>Sidecar: POST /predict (merged video/source/user/assumed inputs)
        Sidecar-->>App: Severity verdict + top risk drivers
        App-->>User: Liquid Glass Video Theater + Verdict + Editable Readings
    end
```

---

## 3. Dataset and Selected Features

### 3.1 Primary ML Dataset
* **Data Source:** Official US **NHTSA Crash Report Sampling System (CRSS), 2019–2024** (nationally representative probability sample of police-reported motor-vehicle crashes).
* **Unit of Observation:** **One person** involved in a police-reported crash.
* **Relational ETL (`crss_etl.py`):** Joins raw annual `accident.csv`, `vehicle.csv`, and `person.csv` tables on `CASENUM`:
  * Vehicle occupants join to their own vehicle `(CASENUM, VEH_NO)`.
  * Non-motorists (pedestrians and cyclists, `VEH_NO == 0`) join to the striking vehicle `(CASENUM, STR_VEH)`.
  * The **`counterpart`** feature is engineered by identifying the heaviest *other* vehicle in the same crash using a mass-ordered `BODY_TYP` hierarchy (heavy trucks/buses > light trucks/SUVs/vans/pickups > passenger cars > motorcycles).
* **Total Valid Records:** **752,334 persons** across **318,965 crashes** (representing **36,339,343** survey-weighted national crashes over 2019–2024).

### 3.2 Strict Chronological Splitting Protocol
To prevent temporal and same-crash leakage, splits are partitioned strictly by year and month:

| Split | Time Period | Rows | Share | Role in Pipeline |
| :--- | :--- | :---: | :---: | :--- |
| **`train`** | 2019 – 2022 | **513,363** | 68.24% | Fit `TabularPreprocessor`, train PyTorch ResNet & CatBoost, compute reference scenarios |
| **`valid_a`** | Jan – Jun 2023 | **56,869** | 7.56% | Early stopping for both members and grid search for ensemble blend weight ($w = 0.45$) |
| **`valid_b`** | Jul – Dec 2023 | **60,671** | 8.06% | Temperature + vector calibration, triage & alert thresholds, permutation importance |
| **`test`** | Full Year 2024 | **121,431** | 16.14% | **Frozen once-only verification** scored through the production `ModelBundle` |
| **Total** | **2019 – 2024** | **752,334** | **100%** | — |

### 3.3 Target Variable & Class Distribution (`INJ_SEV` — KABCO Scale)
Ambiguous codes (`5` injured/severity unknown, `6` died prior to crash, `9` unknown) are dropped prior to splitting:

| Target Class | KABCO Mapping | Train Prior (2019–2022) | 2024 Test Support | 2024 Test Share |
| :--- | :--- | :---: | :---: | :---: |
| **`Uninjured`** | `O` — No apparent injury | 68.67% | 83,866 | 69.06% |
| **`Minor`** | `C` possible + `B` suspected minor | 24.89% | 29,647 | 24.41% |
| **`Serious`** | `A` — Suspected serious injury | 5.42% | 6,723 | 5.54% |
| **`Fatal`** | `K` — Fatal injury | 1.02% | 1,195 | 0.98% |

### 3.4 Selected 24 Features & Permutation Importance
The feature schema comprises **21 categorical** and **3 numeric** attributes grouped into three semantic domains:

| Group | Feature | Type | Cardinality / Bounds | Permutation Importance |
| :--- | :--- | :---: | :--- | :---: |
| **Person & Protection (6)** | `airbag` | Categorical | 4 (`deployed`, `not_deployed`, `not_applicable`, `unknown`) | **29.60%** |
| | `ejection` | Categorical | 4 (`not_ejected`, `ejected`, `not_applicable`, `unknown`) | **11.80%** |
| | `protection` | Categorical | 7 (`belt`, `child_seat`, `none`, `helmet`, `no_helmet`, `not_applicable`, `unknown`) | **4.94%** |
| | `age_group` | Categorical | 7 (`0_14`, `15_24`, `25_44`, `45_64`, `65_74`, `75_plus`, `unknown`) | 3.33% |
| | `sex` | Categorical | 3 (`male`, `female`, `unknown`) | 2.36% |
| | `person_role` | Categorical | 5 (`driver`, `front_passenger`, `rear_passenger`, `other_occupant`, `non_motorist`) | 1.67% |
| **Vehicle & Crash (7)** | `collision_type` | Categorical | 11 (`rear_end`, `head_on`, `angle`, `sideswipe`, `fixed_object`, `rollover`, `pedestrian_cyclist`, ...) | **14.38%** |
| | `impact_point` | Categorical | 7 (`front`, `left`, `right`, `rear`, `top_under`, `non_collision`, `unknown`) | **6.24%** |
| | `road_user` | Categorical | 10 (`car`, `suv`, `van`, `pickup`, `large_truck`, `bus`, `motorcycle`, `pedestrian`, `cyclist`, `other`) | **4.88%** |
| | `rollover` | Categorical | 3 (`no`, `yes`, `unknown`) | **4.55%** |
| | `counterpart` | Categorical | 6 (`none`, `car`, `light_truck`, `heavy`, `motorcycle`, `other`) | 2.73% |
| | `vehicle_age` | Numeric | 0 – 40 years | 1.98% |
| | `vehicles_involved` | Categorical | 3 (`1`, `2`, `3_plus`) | 1.47% |
| **Road & Time (11)** | `speed_limit` | Numeric | 5 – 85 mph | 3.28% |
| | `region` | Categorical | 4 (`northeast`, `midwest`, `south`, `west`) | 1.90% |
| | `trafficway` | Categorical | 5 (`undivided`, `divided`, `one_way`, `ramp`, `unknown`) | 1.12% |
| | `junction` | Categorical | 6 (`non_junction`, `intersection`, `driveway`, `interchange`, `other`, `unknown`) | 0.91% |
| | `weather` | Categorical | 7 (`clear`, `cloudy`, `rain`, `snow_sleet`, `fog`, `other`, `unknown`) | 0.79% |
| | `light` | Categorical | 5 (`daylight`, `dawn_dusk`, `dark_lit`, `dark_unlit`, `unknown`) | 0.63% |
| | `urbanicity` | Categorical | 2 (`urban`, `rural`) | 0.54% |
| | `alignment` | Categorical | 3 (`straight`, `curve`, `unknown`) | 0.34% |
| | `surface` | Categorical | 5 (`dry`, `wet`, `snow_ice`, `other`, `unknown`) | 0.27% |
| | `hour` | Numeric | 0 – 23 | 0.24% |
| | `day_of_week` | Categorical | 8 (`1` Sun – `7` Sat + `unknown`) | 0.05% |

### 3.5 Deliberately Excluded Fields (Target Leakage Prevention)
* **`MAX_SEV`, `MAX_VSEV`, `NUM_INJ`, `NUM_INJV`:** Crash- or vehicle-level aggregates of the injury outcome itself.
* **`HOSPITAL`:** Emergency transport occurs as a consequence of the injury.
* **`STRATUM`, `PSU`, `PSUSTRAT`, `WEIGHT`:** CRSS survey sampling strata encode crash severity (`WEIGHT` is used strictly for survey-weighted evaluation and US national analytics, never as a feature).
* **All `*_IM` Multiply-Imputed Columns:** NHTSA's imputation models condition on crash severity; only raw fields are read, with missing entries preserved explicitly as `"unknown"`.
* **`M_HARM`, `TOWED`, `DEFORMED`:** Post-crash damage and most-harmful-event determinations.
* **`ALC_*`, `DRUGS`, `DRINKING`, `SPEEDREL`, `DR_SF*`, `VEH_SC*`:** Investigation-depth-dependent police assessments and toxicology testing ordered disproportionately after severe/fatal collisions.

### 3.6 Complementary Datasets in AccidentIQ
1. **Global Road Safety Atlas (`world_stats.json`, `world_geo.json`):** WHO Global Health Observatory (`RS_198`) modeled road-death rates per 100k population joined with World Bank population (`SP.POP.TOTL`) and Natural Earth country polygons across **185 countries** and **24 years (2000–2023)**, including sex-specific rates and 95% uncertainty intervals.
2. **US Survey-Weighted Analytics (`us_stats.json`):** Nationally weighted CRSS 2019–2024 summaries across 15 risk factors and a Day × Hour severity heatmap.
3. **Public-Domain Crash Video Library (`Resources/videos`):** **19 real-world public-domain clips** spanning 4 groups (severe/fatal police incidents, dashcams, fixed security cameras, NHTSA NCAP crash test) sourced from LAPD, Turkish Traffic Police (EGM), NHTSA, 11foot8, and Wikimedia Commons.

---

## 4. AI Implementation

### 4.1 Technology Stack
* **Python ML Pipeline:** Python 3.12, `PyTorch 2.15.0` (Apple Silicon MPS training; CPU inference capped at ≤4 threads), `CatBoost`, `NumPy`, `Pandas`, `SciPy`, `scikit-learn` (evaluation), `pytest` (59 unit tests).
* **Swift Vision & Application Layer:** Swift / SwiftUI, `AVFoundation`, `Vision`, `SceneKit`, `Swift Charts`, `XCTest` (84 unit tests).

### 4.2 Member 1 — PyTorch Tabular ResNet (`tabular_nn.py`)
* **Entity Embeddings:** Each of the 21 categorical features maps through a learned `nn.Embedding(card + 1, dim)` table (index `0` reserved for unseen values), with dimensionality:
  $$\text{dim}(c) = \text{clip}\!\left(\text{round}\!\left(1.6 \cdot (c + 1)^{0.56}\right),\; 4,\; 16\right)$$
  followed by `embedding_dropout = 0.05`.
* **Numeric Quantile-Normal Transform (`TabularPreprocessor`):** Fitted exclusively on 2019–2022 training rows using 256 quantiles with tie-collapsing rank interpolation and inverse normal CDF (`scipy.special.ndtri`, clipped to $[10^{-4}, 1 - 10^{-4}]$), paired with binary missing-value indicators (`numeric_width = 6`). Serialized cleanly as JSON (`preprocessor.json`, zero pickle files).
* **Architecture (`615,049` Trainable Parameters):**
  * Linear input stem projecting concatenated embeddings + numeric channels to `d_model = 192`.
  * **4 Pre-Norm Residual Blocks** (`hidden_factor = 2`, inner width `384`):
    $$x_{\ell+1} = x_\ell + \text{Dropout}_{0.18}\!\left(W_2 \cdot \text{Dropout}_{0.18}\!\left(\text{SiLU}\!\left(W_1 \cdot \text{LayerNorm}(x_\ell)\right)\right)\right)$$
  * Classification head: `LayerNorm(192) → SiLU → Linear(192, 4)`.
* **Optimization:** `CrossEntropyLoss`, `AdamW` (`lr = 2e-3`, `weight_decay = 3e-4`), `OneCycleLR` (`pct_start = 0.08`, `div_factor = 10`, `final_div_factor = 100`), `batch_size = 1024`, gradient norm clipping `2.0`, trained for **18 epochs** (best epoch 12) with **Top-3 checkpoint weight averaging** in **232 seconds** on Apple Silicon MPS.

### 4.3 Member 2 — CatBoost Gradient-Boosted Trees (`train_hybrid.py`)
* **Model:** `CatBoostClassifier` (`MultiClass` oblivious trees with native categorical handling).
* **Hyperparameters:** `depth = 8`, `learning_rate = 0.055`, `l2_leaf_reg = 8.0`, `random_strength = 1.2`, `one_hot_max_size = 16`, early stopping `od_wait = 120` on `valid_a`.
* **Result:** **1,024 trees** trained in **365 seconds**.

### 4.4 Hybrid Blending, Calibration & Selective Decision Policy (`calibration.py`)
1. **Weighted Geometric Blend in Log-Space (tuned on `valid_a`):**
   $$z = w \cdot \log(p_{\text{ResNet}}) + (1 - w) \cdot \log(p_{\text{CatBoost}})$$
   Grid search selected **$w = 0.45$** (reducing `valid_a` log-loss from `0.5617` ResNet-only and `0.5613` CatBoost-only to `0.5590`).
2. **Regularized Vector Temperature Scaling (tuned on `valid_b`):**
   $$p = \text{softmax}\!\left(\frac{z}{T} \odot s + b\right)$$
   with scalar temperature $T = 0.9910$, per-class scales $s = [0.9790, 0.9744, 1.0083, 0.9642]$, and centered biases $b = [+0.0400, -0.0465, +0.0437, -0.0372]$ optimized via BFGS with $L_2$ regularization ($\lambda = 10^{-3}$).
3. **Selective Injury Triage Policy (tuned on `valid_b`):**
   * Classify **`injured`** if $P(\text{injury}) = 1 - P(\text{Uninjured}) \ge 0.81$.
   * Classify **`uninjured`** if $P(\text{injury}) \le 0.17$.
   * **Abstain (`uncertain`)** inside $(0.17, 0.81)$, presenting calibrated probabilities rather than guessing.
   * Raise a **`severe_alert`** whenever $P(\text{Serious}) + P(\text{Fatal}) \ge 0.25$.

### 4.5 Counterfactual Explainability (`explain.py`)
For each prediction, 14 semantic feature groups are evaluated in a single batched forward pass by resetting each group one at a time to the *typical recorded crash for the same road user*:
$$\text{effect}(g) = P_{\text{severe}}(x) - P_{\text{severe}}\!\left(x_{g \leftarrow \text{typical}(\text{road\_user})}\right)$$
Physical coherence constraints guarantee meaningful counterfactuals (e.g., pedestrians are never assigned seat belts), complemented by `features.coherence_issues` input validation.

### 4.6 On-Device Computer Vision Pipeline (`VideoAnalyzer.swift`, `VideoInference.swift`)
Runs 100% locally on macOS without external APIs:
1. **Frame Extraction:** Samples up to 90 seconds (≤720 frames at ~12 fps, 480 px width) via `AVFoundation`.
2. **Dense Optical Flow (`VNGenerateOpticalFlowRequest`):** Measures global camera motion, radial expansion (distinguishing moving dashcams from fixed CCTV), foreground object speed, and lateral motion share.
3. **Five-Signal Impact Localization (`MotionTrack`):** Combines 90th-percentile-normalized `jerk`, `stop`, `burst`, `brake`, and `flash` signals to isolate the primary impact peak (prominence $\ge 2.4$), detect secondary pileup impacts, and extract pre-impact motion cues (fast approach, sudden braking, vehicle cut-in, multiple impacts).
4. **Scene Classification & Overlay OCR:** Uses `VNClassifyImageRequest` (weather, lighting, urban/rural context, vehicle classes) and `VNRecognizeTextRequest` Revision 2 (dashcam/CCTV clock timestamps and on-screen km/h or mph speed overlays).
5. **Provenance-Tracked Tabular Handoff:** Maps inferred attributes to the 24 CRSS inputs with explicit confidence and provenance tags (`From the clip`, `From the source`, `Seen on review`, `Set by you`, `Assumed`) and scores them live through `POST /predict`.

---

## 5. Performance Evaluation

All final test metrics below were computed **exactly once** on the untouched **2024 CRSS test year (121,431 persons)** through the exact `ModelBundle` serving path used in production.

### 5.1 Pre-Registered Release Gates (2024 Test Set)

| Release Gate | 2024 Test Value | Required Minimum | Status |
| :--- | :---: | :---: | :---: |
| Selective Triage Accuracy (decided cases) | **92.64%** | $\ge 90.0\%$ | **PASS** |
| Selective Triage Coverage | **56.36%** (68,443 rows) | $\ge 50.0\%$ | **PASS** |
| Selective Triage Balanced Accuracy | **85.95%** | $\ge 80.0\%$ | **PASS** |
| Severe Binary Accuracy (threshold 0.52) | **94.14%** | $\ge 90.0\%$ | **PASS** |
| Severe Binary ROC-AUC | **0.9042** (weighted: **0.9325**) | $\ge 0.85$ | **PASS** |
| Gain over Majority Baseline on Decided Cases | **+16.32 pp** | $\ge +5.0$ pp | **PASS** |
| Log-Loss Improvement over Prior Baseline | **-0.2547** (`0.8056 → 0.5510`) | $> 0.0$ | **PASS** |

### 5.2 Validation (`valid_b` 2023 H2) vs. Final Test (`2024`) Metrics

| Task & Metric | Validation B (60,671) | Final Test 2024 (121,431) | Majority / Prior Baseline (2024) |
| :--- | :---: | :---: | :---: |
| **Selective Triage — Accuracy (decided)** | 93.02% | **92.64%** | 76.32% |
| **Selective Triage — Coverage / Balanced Acc / Macro-F1** | 55.93% / 87.23% / 89.89% | **56.36% / 85.95% / 88.92%** | — |
| **Selective Triage — Injured Prec / Recall / F1** | 94.85% / 75.80% / 84.27% | **94.43% / 73.24% / 82.50%** | — |
| **Selective Triage (Survey-Weighted) — Acc / Coverage** | 94.35% / 55.79% | **94.30% / 57.18%** | 90.12% |
| **Any-Injury Binary (All rows, thr 0.50): Acc / F1 / ROC-AUC / PR-AUC** | 82.61% / 68.65% / 0.8734 / 0.8011 | **82.15% / 67.01% / 0.8674 / 0.7894** | 69.06% |
| **Severe/Fatal Alert (F1-optimal thr 0.25): Prec / Recall / F1 / ROC-AUC** | 43.41% / 52.88% / 47.68% / 0.9058 | **43.32% / 51.28% / 46.96% / 0.9042** | 6.52% prevalence |
| **Severe/Fatal Binary (thr 0.52): Acc / Prec / Spec / ECE** | 94.07% / 68.61% / 99.35% / 0.0024 | **94.14% / 69.06% / 99.43% / 0.0022** | 93.48% |
| **Fatal One-vs-Rest: ROC-AUC / PR-AUC / ECE** | 0.9515 / 0.2739 / 0.00077 | **0.9585 / 0.2900 / 0.00053** | 0.98% prevalence |
| **4-Class Multiclass (All rows): Acc / Macro-F1 / Log-Loss / Brier / Top-ECE** | 77.54% / 46.46% / 0.5480 / 0.3155 / 0.0050 | **77.28% / 45.78% / 0.5510 / 0.3181 / 0.0065** | 69.06% / 0.8056 |
| **Selective 4-Class (conf $\ge 0.80$): Accuracy / Coverage** | 91.03% / 53.52% | **90.68% / 54.47%** | 86.38% |

### 5.3 Per-Class Breakdown & 4×4 Confusion Matrix (Test 2024, n = 121,431)

| Class | Precision | Recall | F1-Score | OvR ROC-AUC | OvR PR-AUC | ECE | Support |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **`Uninjured`** | 82.11% | 94.28% | 87.78% | 0.8674 | 0.9285 | 0.0067 | 83,866 |
| **`Minor`** | 60.07% | 46.23% | 52.25% | 0.8111 | 0.5968 | 0.0065 | 29,647 |
| **`Serious`** | 45.38% | 13.37% | 20.66% | 0.8874 | 0.3233 | 0.0021 | 6,723 |
| **`Fatal`** | 51.04% | 14.39% | 22.45% | **0.9585** | 0.2900 | **0.0005** | 1,195 |

**4×4 Confusion Matrix (Rows = Actual, Columns = Predicted):**

| Actual \ Predicted | Uninjured | Minor | Serious | Fatal |
| :--- | :---: | :---: | :---: | :---: |
| **Uninjured** | **79,071** | 4,602 | 184 | 9 |
| **Minor** | 15,326 | **13,705** | 565 | 51 |
| **Serious** | 1,759 | 3,960 | **899** | 105 |
| **Fatal** | 141 | 549 | 333 | **172** |

### 5.4 Ensemble Ablation & Version Progression (Test 2024)
The hybrid blend outperforms both individual model families across every single ranking and probabilistic metric, and `v2.0` meaningfully improves over `v1.0`:

| Model | Log-Loss ↓ | Severe ROC-AUC ↑ | Injury ROC-AUC ↑ | Fatal ROC-AUC ↑ | Triage Acc ↑ | Triage Bal-Acc ↑ | Top-Label ECE ↓ |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| PyTorch Tabular ResNet only | 0.5538 | 0.9031 | 0.8661 | 0.9571 | — | — | — |
| CatBoost GBDT only | 0.5530 | 0.9028 | 0.8668 | 0.9574 | — | — | — |
| CRSS Hybrid v1.0 | 0.5521 | 0.9035 | 0.8668 | 0.9579 | 91.57% | 83.13% | 0.0076 |
| **CRSS Hybrid v2.0 (Active)** | **0.5510** | **0.9042** | **0.8674** | **0.9585** | **92.64%** | **85.95%** | **0.0065** |

### 5.5 Benchmarked Training, Inference Latency & Automated Test Coverage
Measured directly on Apple Silicon using the active `ModelBundle`:

| Operation | Median Latency | Notes |
| :--- | :---: | :--- |
| **Full Training (ResNet + CatBoost)** | **597 s (~10 min)** | 232 s ResNet (MPS) + 365 s CatBoost (CPU) |
| **Cold Bundle Load + SHA-256 + Self-Test** | **581.9 ms** | Executed once at app startup |
| **Single Prediction (`predict`)** | **4.13 ms** | Mean 4.23 ms, p95 4.97 ms |
| **Prediction + 14 Counterfactual Drivers** | **9.29 ms** | 16 rows scored in one batch forward pass |
| **34-Scenario Batch (`predict_batch`)** | **5.16 ms** | **0.15 ms per scenario** |
| **24-Hour Sensitivity Profile (`profile`)** | **4.98 ms** | Real-time interactive UI responsiveness |
| **Automated Test Suites** | **143 / 143 Passed** | 84 Swift XCTests + 59 Python pytests (0 failures) |

---

## 6. System Deployment (`AccidentIQ` macOS Desktop Application)

### 6.1 Engineering & Design Architecture
* **Native Liquid Glass Design System:** Built in SwiftUI with macOS 26 native `.glassEffect` / `GlassEffectContainer` (`Theme.swift`, `GlassComponents.swift`), automatic translucent material fallbacks on macOS 14–15, and full Reduce Transparency / Reduce Motion accessibility compliance. Monochrome chrome reserves color strictly for data semantics (red = fatal/high risk/impact, amber = serious/elevated/motion energy, cyan = typical, green = lower risk).
* **Full Arabic (RTL) & English (LTR) Bilingual Support:** Seamless live language switching with Unicode bidirectional isolation (`ltrIsolated`) for numeric values and culturally accurate Arabic number agreement, while keeping universal time axes and charts left-to-right.
* **Self-Healing Local Sidecar (`MLEngine.swift`):** Automatically locates or provisions a managed Python virtual environment (`~/Library/Application Support/AccidentIQ/venv`), launches `ml_server.py` on loopback `127.0.0.1:<ephemeral>`, enforces SHA-256 verification of every model artifact, and cleanly shuts down the sidecar when the app exits.

### 6.2 Six Integrated Application Screens
1. **Globe (`GlobeScreen`):** Hardware-accelerated 3D **SceneKit** globe and 2D flat map of **185 countries (2000–2023 WHO data)** with 3D elevation bars, floating Liquid Glass `TimeBar`, grouped `MapControls`, searchable ranking inspector, and detailed country cards.
2. **Country Comparison (`CompareScreen`):** Head-to-head comparison of any two countries with a rate-ratio lens, year stepper, side-by-side KPI tape card, and historical trend chart against the global average.
3. **Predict Severity (`PredictScreen`):** 34 curated crash scenarios scored in a single batch, 270° severity arc gauge, selective triage & severe-alert status chips, 4-class probability bars with CRSS baseline ticks, 14-group `RiskDriversCard`, and live sensitivity profiles (`hour`, `speed_limit`, `vehicle_age`, `age_group`).
4. **Crash Videos (`VideoScreen` + `VideoPlayer.swift`):**
   * **Liquid Glass Video Theater:** Edge-to-edge 16:9 hardware-accelerated `AVPlayerLayer` viewport with a floating top Liquid Glass HUD (interactive Impact Jump beacon, `0.25× / 0.5× / 1× / 1.5×` slow-motion selector, audio mute/unmute, sensitive-clip re-hide control, and expanded full-window Cinema Mode with keyboard shortcuts) and a floating bottom Liquid Glass transport dock (prominent white Play/Pause lens, `±0.25 s` precision step buttons, and an interactive impact-marked Liquid Glass scrubber with hover timecode preview and morphing drag lens).
   * **Synchronized Analysis Dock:** Directly connects the video to its live `MotionTimeline` chart, compact impact facts + Replay Impact control, and 3-frame `KeyFrameStrip` (1 s before, at impact, 1 s after) with overlaid frosted timecode pills and active-frame highlight.
   * **Sensitive Footage Shield (`ClipCover`):** Centered frosted Liquid Glass warning card veiling fatal/severe real footage until explicitly revealed.
   * **19 Bundled Clips + Drag-and-Drop Local Clips:** Full per-feature provenance indicators (`From the clip · confidence%`, `From the source`, `Seen on review`, `Set by you`, `Assumed`) with inline correction menus that immediately re-score severity.
5. **US Insights (`InsightsScreen`):** Survey-weighted NHTSA CRSS 2019–2024 analytics featuring KPI cards, 15-factor severity/volume breakdowns (`KSI %`, `Fatal %`, `People`), and a Day × Hour risk heatmap.
6. **About the Model (`ModelScreen`):** Live model-transparency dashboard populated directly from `/meta`, presenting training methodology, verified 2024 metrics against baselines, grouped feature importances, and authoritative data sources.

---

## 7. Methodology, Results, Limitations, and Possible Improvements

### 7.1 Methodology & Key Results Summary
By strictly enforcing leakage-free ETL, chronological 4-way evaluation, hybrid neural + tree ensembling, regularized vector calibration, selective abstention, and SHA-256-verified production parity, `CRSS Hybrid 2.0` passed all 7 pre-registered quality gates on untouched 2024 data—achieving **92.64% triage accuracy** (at **56.36% coverage**), **0.9042 severe ROC-AUC**, **0.9585 fatal ROC-AUC**, **0.0065 ECE**, and **4–9 ms** interactive inference latency inside a self-contained macOS application.

### 7.2 Limitations
1. **Conditional Severity Only:** Estimates injury severity *given a police-reported crash*, not collision occurrence risk (which requires traffic-exposure data such as VMT/ADT).
2. **Geographic Domain Shift:** Trained on US CRSS records; deploying in regions with different vehicle fleets, road designs, restraint compliance, or EMS response times (e.g., Iraq / MENA) requires local recalibration.
3. **Police-Reported Selection & KABCO Noise:** Minor unreported crashes are absent; field-coded KABCO severity and restraint use contain observational noise; CRSS oversamples injury crashes (mitigated transparently by reporting both sample and survey-weighted national metrics).
4. **Severe Class Imbalance:** Fatal (~1.0%) and Serious (~5.4%) outcomes are rare; hard `argmax` classification yields low recall even when ranking quality is strong (`0.9585` Fatal AUC), making calibrated probabilities and alert thresholds (`0.25`) essential.
5. **Exterior Video Observability Limits:** Dashcams and CCTV rarely capture occupant age, sex, seat-belt usage, airbag deployment, or ejection—so those remain editable assumptions. Distant small-pixel impacts can also evade pure optical-flow detectors.
6. **Platform & Runtime Footprint:** Currently targets macOS desktop and requires a local Python runtime on first launch.

### 7.3 Possible Improvements
1. **Regional Domain Adaptation:** Fine-tune or recalibrate class priors and biases using local traffic-police registries for MENA / Iraq deployment.
2. **Deep Object Tracking in Video Analysis:** Augment Apple Vision optical flow with CoreML multi-object detection & tracking (e.g., YOLO/RT-DETR + ByteTrack) to estimate Time-to-Collision (TTC), relative closing velocity, and collision angle even for distant CCTV incidents.
3. **Native CoreML / ONNX Export:** Convert both the Tabular ResNet and CatBoost trees into native CoreML models running directly on the Apple Neural Engine, eliminating the Python sidecar and enabling iPadOS/iOS support.
4. **Conformal Prediction Intervals:** Attach distribution-free confidence sets around predicted severity probabilities.
5. **Ordinal & Cost-Sensitive Objectives:** Explore ordinal neural/tree losses (`Uninjured < Minor < Serious < Fatal`) to further penalize extreme misclassifications.
6. **Exposure-Aware Risk Fusion:** Integrate real-time traffic volume and weather feeds to combine crash-occurrence probability with conditional injury severity.

### 7.4 Recommended Presentation Outline (10 Slides)
1. **Title Slide:** AccidentIQ — Hybrid AI & On-Device Vision for Road Crash Severity Analysis.
2. **Problem Definition & Scope:** Global road-safety burden; conditional severity vs. crash occurrence.
3. **Dataset & Anti-Leakage Engineering:** NHTSA CRSS 2019–2024 (752,334 persons), 24 features, temporal split, excluded post-outcome fields.
4. **System Architecture:** End-to-end block diagram (ETL → Hybrid AI → SHA-256 Bundle → Local Sidecar & Apple Vision → macOS App).
5. **AI Implementation:** PyTorch Tabular ResNet (615k params) + CatBoost (1,024 trees), geometric log-blend, vector calibration, selective triage.
6. **Verified 2024 Test Results:** All 7 gates passed — 92.64% triage accuracy, 0.9042 severe AUC, 0.9585 fatal AUC, 0.0065 ECE, ensemble ablation.
7. **Explainability & Runtime Efficiency:** 14 counterfactual risk drivers, top feature importances (`airbag`, `collision_type`, `ejection`), 4.1–9.3 ms inference latency.
8. **On-Device Video Analysis:** Apple Vision optical flow, 5-signal impact detection, OCR speed/clock parsing, and Liquid Glass Video Theater.
9. **Live Application Demonstration:** Walkthrough of 3D Globe, Predict Severity, and Crash Video Analysis screens.
10. **Limitations, Future Work & Conclusion:** Scientific honesty, CoreML migration, deep video tracking, and regional adaptation.

---

## 8. References
1. National Highway Traffic Safety Administration (NHTSA), *Crash Report Sampling System (CRSS) Analytical User's Manual & Public Data Files (2019–2024)*: https://www.nhtsa.gov/crash-data-systems/crash-report-sampling-system
2. World Health Organization (WHO), *Global Health Observatory — Estimated Road Traffic Death Rate (`RS_198`)*: https://www.who.int/data/gho
3. World Bank Open Data, *Total Population (`SP.POP.TOTL`)*: https://data.worldbank.org/indicator/SP.POP.TOTL
4. Gorishniy, Y., Rubachev, I., Khrulkov, V., & Babenko, A. (2021). *Revisiting Deep Learning Models for Tabular Data (Tabular ResNet)*. NeurIPS.
5. Prokhorenkova, L. et al. (2018). *CatBoost: Unbiased Boosting with Categorical Features*. NeurIPS.
6. Guo, C., Pleiss, G., Sun, Y., & Weinberger, K. Q. (2017). *On Calibration of Modern Neural Networks*. ICML.
7. Apple Developer Documentation — *Vision Framework* & *macOS Liquid Glass Human Interface Guidelines*.
