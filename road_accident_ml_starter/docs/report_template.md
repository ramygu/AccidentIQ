# AI Engineering Mini-Project Report

## Title
**Road Collision Severity Prediction Using Machine Learning (Random Forest)**

## 1. Problem Definition
Describe the problem and the objective: classify the severity of an already-occurring or hypothetical collision under given conditions as Slight, Serious, or Fatal. **Do not claim to predict the probability that a collision happens.** Explain stakeholders, scope and restrictions.

## 2. System Architecture
Insert `system_architecture.png`. Explain input collection, feature preprocessing, chronological dataset split, model training, evaluation, saved model and web application.

## 3. Dataset
Source: UK Department for Transport (DfT) Road Safety Open Data, STATS19. Link: https://www.gov.uk/government/statistical-data-sets/road-safety-open-data

Record source file: `uk_all_collisions.csv` (specify exact file date and years checked locally).

Columns/Features: `weather_conditions`, `road_type`, `light_conditions`, `road_surface_conditions`, `urban_or_rural_area`, `day_of_week`, `junction_detail`, `speed_limit`, derived `hour` from `time`.

Target: `accident_severity` or `collision_severity`, mapping 1=Fatal, 2=Serious, 3=Slight. Describe how label codes were verified against the official data guide.

Explain cleaning, missing codes and categorical encoding. Explain why `number_of_casualties` and post-incident variables are deliberately excluded to prevent target leakage. **State precisely how many records were read and how many were used for training.** If `train_fraction=0.03`, report that training used a sample rather than all 1.5GB.

## 4. AI Implementation
Language: Python. Libraries: pandas, numpy, scikit-learn, joblib. Classifier: RandomForestClassifier. Missing value imputation, One-Hot Encoding, train/validation/test split by year. The full preprocessing and model are saved in `outputs/model.joblib`.

Include screenshot of the terminal showing training, script summary and files generated. Include algorithm settings (n_estimators, max_depth, min_samples_leaf, class_weight, random_state).

## 5. Performance Evaluation
Fill from YOUR OWN `outputs/metrics.json` after running on the dataset:

| Metric | Validation | Test |
| --- | --- | --- |
| Accuracy | [fill] | [fill] |
| Balanced Accuracy | [fill] | [fill] |
| Macro F1 | [fill] | [fill] |
| Fatal Recall | [fill] | [fill] |

Insert `outputs/confusion_matrix_test.png` and `outputs/feature_importance.png`. Discuss class imbalance, cases of serious/fatal misclassification, and uncertainty. Do not equate global accuracy with safety performance. Prefer final test result on untouched most-recent year.

## 6. System Deployment
Local Streamlit interface: `streamlit run app.py`. Include screenshots of input form, predicted class and the class probability bar chart. Optional REST API demonstration from `http://127.0.0.1:8000/docs` and `POST /predict`.

## 7. Limitations and Future Improvements
- Historical police-reported personal-injury collisions only (selection bias).
- Dataset reflects Britain; may not transfer to Iraq.
- Weather, surface and light codes may be uncertain at prediction time.
- Class imbalance may cause poor recall for Fatal collisions.
- Class probability output is not automatically calibrated.
- More recent weather/traffic exposure datasets would be needed for true collision occurrence prediction.
- Possible improvements: tune hyperparameters on validation years; compare LightGBM, calibrate on separate validation data; external validation, better user-friendly code mapping.

## 8. Conclusion
Summarize results actually achieved. Avoid invented accuracy figures.

## References
1. Department for Transport, Road safety open data: https://www.gov.uk/government/statistical-data-sets/road-safety-open-data
2. scikit-learn documentation: https://scikit-learn.org/stable/modules/ensemble.html#forest
3. Reference repository (inspiration only): https://github.com/varadsa2005/Road-Accident-Severity-Prediction-ML
