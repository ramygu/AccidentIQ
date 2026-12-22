<div align="center">

<img src="RoadRiskAtlas/Resources/AppIcon-1024.png" width="120" alt="AccidentIQ app icon">

# AccidentIQ

**Crash injury severity prediction, crash video analysis and a world road-safety atlas, in one native macOS app.**

![Platform](https://img.shields.io/badge/macOS-14%2B-black)
![Swift](https://img.shields.io/badge/SwiftUI-SceneKit-orange)
![Python](https://img.shields.io/badge/Python-3.11%2B-blue)
![ML](https://img.shields.io/badge/PyTorch-CatBoost-red)
![License](https://img.shields.io/badge/License-All%20rights%20reserved-lightgrey)

**English** · [العربية](README_AR.md)

<img src="docs/images/hero.jpg" width="100%" alt="AccidentIQ overview">

</div>

## Overview

When a crash happens, how badly is a person likely to be hurt? AccidentIQ estimates the chance of four outcomes
(**uninjured, minor, serious, fatal**) for one person in a police-reported US crash, and shows which factors raise or
lower that chance.

The model was trained, tuned and tested on records of **752,334 people** in **318,965 crashes** recorded by the US National Highway Traffic Safety
Administration (NHTSA) from 2019 to 2024. The model and the video analysis run on the Mac itself; no crash data or
video is sent to a cloud service. The interface is available in English and Arabic, with full right-to-left layout.

> AccidentIQ estimates severity **given that a crash has happened**. It does not predict whether a crash will happen.

## The app

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <img src="docs/images/globe.jpg" width="100%" alt="Globe"><br>
      <strong>Globe</strong><br>
      Road death rates for 185 countries, 2000–2023, in 3D or on a flat map.
    </td>
    <td width="50%" align="center" valign="top">
      <img src="docs/images/compare.jpg" width="100%" alt="Compare"><br>
      <strong>Compare</strong><br>
      Two countries side by side, with world rank and change since 2000.
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <img src="docs/images/predict.jpg" width="100%" alt="Predict Severity"><br>
      <strong>Predict Severity</strong><br>
      34 ready-made scenarios, four probabilities and what moves the risk.
    </td>
    <td width="50%" align="center" valign="top">
      <img src="docs/images/videos.jpg" width="100%" alt="Crash Videos"><br>
      <strong>Crash Videos</strong><br>
      Finds the impact in a clip and estimates severity. 19 clips included.
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <img src="docs/images/insights.jpg" width="100%" alt="US Insights"><br>
      <strong>US Insights</strong><br>
      Survey-weighted national figures by year, risk factor, day and hour.
    </td>
    <td width="50%" align="center" valign="top">
      <img src="docs/images/about.jpg" width="100%" alt="About the Model"><br>
      <strong>About the Model</strong><br>
      What it estimates, how it learned and how accurate it is.
    </td>
  </tr>
</table>

## How it works

<div align="center"><img src="reports/accidentiq-architecture.png" width="85%" alt="System architecture"></div>

1. **Data.** `crss_etl.py` joins the crash, vehicle and person tables into one row per person.
2. **Inputs.** 24 facts about the road, vehicle, crash and person. Fields that reveal the outcome, such as hospital
   transport, vehicle damage and injury totals, are excluded to prevent data leakage.
3. **Two models.** A PyTorch Tabular ResNet (615,049 parameters) and CatBoost (1,024 trees), blended 0.45 / 0.55.
4. **Calibration.** Probabilities are adjusted so that a stated 20% matches about 20 in 100 similar cases.
5. **Decision rule.** The model gives a firm injured / uninjured answer only when it is confident. Otherwise it shows
   the probabilities and gives no verdict.
6. **Explanation.** Each of 14 factor groups is reset to its typical value to measure its effect on the risk.
7. **Serving.** `ml_server.py` runs on `127.0.0.1` and checks the SHA-256 hash of every model file before loading it.
8. **Video.** Apple Vision provides optical flow, scene classification and text recognition. Every value shown for a
   clip is labelled with where it came from.

## Results

Model **CRSS Hybrid 2.0**, tested on **121,431 people from 2024**, a year not used for training or tuning.

| Task | Result | Baseline |
| --- | ---: | ---: |
| Injured or not, when the model gives a firm answer (56.4% of people) | **92.6%** accuracy | 76.3% |
| Serious or fatal, ranking (ROC-AUC) | **0.904** | 0.500 |
| Fatal, ranking (ROC-AUC) | **0.958** | 0.500 |
| All four levels, every person | 77.3% accuracy | 69.1% |
| Calibration error (top-label ECE) | 0.007 | — |

Accuracy baselines come from always guessing the most common class.

**Test protocol**

| Period | People | Used for |
| --- | ---: | --- |
| 2019–2022 | 513,363 | Training |
| January–June 2023 | 56,869 | Early stopping and blend weight |
| July–December 2023 | 60,671 | Calibration and decision thresholds |
| 2024 | 121,431 | Final test, scored once per model version (1.0 and 2.0) |

Full metrics are in [`verification.json`](road_accident_ml_starter/experiments/crss_hybrid_v2/verification.json).

### Limitations

- The 92.6% figure covers only the 56.4% of people for whom the model gives a firm answer.
- Serious and fatal injuries are rare. As a single best guess across four levels, the model identifies only about 13%
  of serious and 14% of fatal cases, so read the probabilities rather than the top label.
- It was trained on US data only. Results for other countries have not been tested.
- The video detector can miss small, distant or edited impacts. For some included clips the impact time was marked by hand,
  and the app says so.
- This is an educational project, not a tool for medical, emergency, legal or insurance decisions.

## Getting started

**You need** macOS 14 or later, Xcode (with its command-line tools) and Python 3.11 or later (3.12 recommended).

```bash
git clone https://github.com/ramygu/AccidentIQ.git
cd AccidentIQ
bash RoadRiskAtlas/setup_ml.sh      # installs PyTorch and CatBoost in a private environment
cd RoadRiskAtlas && bash build_app.sh  # builds dist/AccidentIQ.app
open dist/AccidentIQ.app
```

You can also open `AccidentIQ.xcodeproj` in Xcode and run the `RoadRiskAtlas` scheme after the setup step.

### Tests

```bash
swift test --package-path RoadRiskAtlas

cd road_accident_ml_starter
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python -m pytest tests -q
```

### Training again

The joined table (`data/crss/crss_persons.parquet`) is included, so training works without the raw files:

```bash
cd road_accident_ml_starter
.venv/bin/python train_hybrid.py --help
```

The raw CSV files (about 4 GB) are not in the repository because several exceed GitHub's 100 MB file limit. To rebuild
the table, download `https://static.nhtsa.gov/nhtsa/downloads/CRSS/<year>/CRSS<year>CSV.zip` for 2019–2024, extract each
into `data/crss/raw/<year>/`, then run `crss_etl.py`.

## Repository layout

```text
AccidentIQ/
├── AccidentIQ.xcodeproj          Xcode project
├── RoadRiskAtlas/                macOS app
│   ├── Sources/                  SwiftUI, SceneKit, video analysis (49 Swift files)
│   ├── Tests/                    Swift tests
│   ├── Resources/                Icon, flags, statistics, 19 clips
│   ├── tools/                    Data preparation, icon and bundling scripts
│   ├── setup_ml.sh               Installs the Python runtime
│   └── build_app.sh              Builds the app
├── road_accident_ml_starter/     Machine learning
│   ├── crss_etl.py               Raw tables to one row per person
│   ├── features.py               The 24 inputs and the excluded fields
│   ├── tabular_nn.py             PyTorch network
│   ├── train_hybrid.py           Training, blending and verification
│   ├── calibration.py            Probability calibration
│   ├── explain.py                Factors behind each estimate
│   ├── ml_server.py              Local prediction server
│   ├── experiments/              Trained models 1.0 and 2.0 with their metrics
│   ├── docs/                     Early planning drafts from a previous model
│   └── tests/                    Python tests
├── reports/                      Reports and slides (English and Arabic)
└── docs/images/                  Pictures used on this page
```

## Documents

- [Project report (English)](reports/AccidentIQ_Report_EN.md) · [Project report (Arabic)](reports/AccidentIQ_Report_AR.md)
- [Model documentation](road_accident_ml_starter/README.md)

## Data sources

NHTSA CRSS (US crashes), WHO Global Health Observatory (road death rates), World Bank (population), Natural Earth via
geo-countries (borders) and Wikimedia Commons (clips). Credits and licences are in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

> **Content note:** some included clips show real crashes in which people were killed or badly hurt.

## Author and copyright

Created by **Ramy Mohammed** ([@ramygu](https://github.com/ramygu)).

Copyright © 2026 Ramy Mohammed. All rights reserved. You may view this project for reference and academic evaluation.
Copying, modifying, redistributing or using it in another product requires written permission. See [LICENSE](LICENSE).
Third-party data, clips and libraries belong to their owners.
