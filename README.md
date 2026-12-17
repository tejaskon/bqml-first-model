# First Model in BigQuery ML

Trains a logistic regression model (`logistic_reg`) on the Google Analytics sample dataset, evaluates on held-out dates, and writes batch predictions to BigQuery.


# BigQuery ML End-to-End Runbook

**Document Purpose:** Operational step-by-step runbook to provision, execute, verify, version-control, monitor, troubleshoot, and decommission the `bqml_lab` BigQuery ML workflow.

---

## 1. Environment & Scope

| Parameter | Value |
| :--- | :--- |
| **GCP Project ID** | `white-watch-464115-t0` |
| **Region / Location** | `us-east1` *(enforced by Organization Resource Location Policy)* |
| **BigQuery Dataset** | `bqml_lab` |
| **Model Type** | Logistic Regression (`LOGISTIC_REG`) |
| **Primary Objects** | `train_sessions`, `eval_sessions`, `sample_model`, `batch_predictions`, `Matrix`, `model_eval_history` |
| **Git Repository** | `~/bqml-first-model` (`origin/main` on GitHub) |
| **SSH Identity** | `~/.ssh/id_ed25519_github` |

### Architecture Summary
1. **Training:** `bqml_lab.sample_model` learns weights from `bqml_lab.train_sessions` (`os`, `is_mobile`, `country`, `pageviews` predicting `label`).
2. **Evaluation:** `ML.EVALUATE` scores the model against held-out `bqml_lab.eval_sessions`.
3. **Batch Prediction:** `ML.PREDICT` scores `eval_sessions` and writes results to `bqml_lab.batch_predictions`.
4. **Comparison Matrix:** `bqml_lab.Matrix` compares `expected_result` vs. `actual_result` with match indicators and overall accuracy.
5. **Reporting & Alerting:** `bqml_lab.model_eval_history` logs each evaluation run and flags when accuracy drops below `0.80`.

---

## 2. Prerequisites & Access Setup

### 2.1 GCP Project & Location Check
```bash
gcloud config set project white-watch-464115-t0
gcloud config get-value project
```
*Expected Output:* `white-watch-464115-t0`

### 2.2 GitHub SSH Authentication
Ensure `ssh-agent` is running and `~/.ssh/config` maps `github.com` to `id_ed25519_github`.

```bash
eval "$(ssh-agent -s)"
ssh-add ~/.ssh/id_ed25519_github

cat << 'EOF' >> ~/.ssh/config

Host github.com
  HostName github.com
  User git
  IdentityFile ~/.ssh/id_ed25519_github
  IdentitiesOnly yes
EOF
chmod 600 ~/.ssh/config

# Verify authentication
ssh -T git@github.com
```
*Expected Output:* `You've successfully authenticated, but GitHub does not provide shell access.`

---

## 3. Dataset Initialization

Create the `bqml_lab` dataset strictly in `us-east1`:

```bash
bq --location=us-east1 mk -d \
  --description "BigQuery ML end-to-end lab dataset (us-east1)" \
  white-watch-464115-t0:bqml_lab
```

Verify the dataset exists in the correct region:
```bash
bq ls --location=us-east1
```

*(Ensure `train_sessions` and `eval_sessions` are staged inside `bqml_lab` in `us-east1` before proceeding to Step 4.)*

---

## 4. Pipeline Execution Runbook

### Step 4.1: Train the Model (`sql/01_create_model.sql`)
```bash
bq query --use_legacy_sql=false --location=us-east1 '
CREATE OR REPLACE MODEL `bqml_lab.sample_model`
OPTIONS (
  model_type = "LOGISTIC_REG",
  input_label_cols = ["label"]
) AS
SELECT
  label,
  os,
  is_mobile,
  country,
  pageviews
FROM
  `bqml_lab.train_sessions`;
'
```
*Verification:*
```bash
bq show --location=us-east1 bqml_lab.sample_model
```

### Step 4.2: Evaluate Model Performance (`sql/02_evaluate_model.sql`)
```bash
bq query --use_legacy_sql=false --location=us-east1 '
SELECT
  *
FROM
  ML.EVALUATE(
    MODEL `bqml_lab.sample_model`,
    (
      SELECT
        label,
        os,
        is_mobile,
        country,
        pageviews
      FROM
        `bqml_lab.eval_sessions`
    )
  );
'
```
*Verification:* Confirm `precision`, `recall`, `accuracy`, `f1_score`, `log_loss`, and `roc_auc` are returned.

### Step 4.3: Run Batch Predictions (`sql/03_batch_predict.sql`)
```bash
bq query --use_legacy_sql=false --location=us-east1 '
CREATE OR REPLACE TABLE `bqml_lab.batch_predictions` AS
SELECT
  fullVisitorId,
  visitId,
  country,
  os,
  is_mobile,
  pageviews,
  label AS actual_label,
  predicted_label,
  predicted_label_probs
FROM
  ML.PREDICT(
    MODEL `bqml_lab.sample_model`,
    (
      SELECT
        fullVisitorId,
        visitId,
        label,
        os,
        is_mobile,
        country,
        pageviews
      FROM
        `bqml_lab.eval_sessions`
    )
  );
'
```
*Verification:*
```bash
bq query --use_legacy_sql=false --location=us-east1 \
  'SELECT * FROM `bqml_lab.batch_predictions` LIMIT 10;'
```

### Step 4.4: Build Comparison Matrix (`sql/04_create_matrix.sql`)
> **Note:** Input `label` is explicitly aliased to `expected_label` to avoid column ambiguity with `predicted_label_probs.label`.

```bash
bq query --use_legacy_sql=false --location=us-east1 '
CREATE OR REPLACE TABLE `bqml_lab.Matrix` AS
WITH scored AS (
  SELECT
    fullVisitorId,
    visitId,
    country,
    os,
    expected_label AS expected_result,
    predicted_label AS actual_result,
    prob.prob AS predicted_transaction_prob,
    IF(predicted_label = expected_label, TRUE, FALSE) AS is_match,
    IF(predicted_label = expected_label, 1.0, 0.0) AS row_accuracy
  FROM
    ML.PREDICT(
      MODEL `bqml_lab.sample_model`,
      (
        SELECT
          fullVisitorId,
          visitId,
          label AS expected_label,
          os,
          is_mobile,
          country,
          pageviews
        FROM
          `bqml_lab.eval_sessions`
      )
    ),
    UNNEST(predicted_label_probs) AS prob
  WHERE
    prob.label = 1
)
SELECT
  fullVisitorId,
  visitId,
  country,
  os,
  expected_result,
  actual_result,
  ROUND(predicted_transaction_prob, 4) AS predicted_transaction_prob,
  is_match,
  row_accuracy,
  ROUND(AVG(row_accuracy) OVER (), 4) AS overall_accuracy
FROM
  scored
ORDER BY
  visitId;
'
```
*Verification:*
```bash
bq query --use_legacy_sql=false --location=us-east1 \
  'SELECT * FROM `bqml_lab.Matrix` ORDER BY visitId;'
```

### Step 4.5: Log Evaluation Metrics & Alert Check (`sql/05_log_eval_metrics.sql`)
```bash
bq query --use_legacy_sql=false --location=us-east1 '
CREATE TABLE IF NOT EXISTS `bqml_lab.model_eval_history` (
  evaluated_at TIMESTAMP,
  model_name STRING,
  source_table STRING,
  total_rows INT64,
  matched_rows INT64,
  accuracy FLOAT64,
  target_threshold FLOAT64,
  alert_triggered BOOL,
  alert_message STRING
);

INSERT INTO `bqml_lab.model_eval_history` (
  evaluated_at,
  model_name,
  source_table,
  total_rows,
  matched_rows,
  accuracy,
  target_threshold,
  alert_triggered,
  alert_message
)
WITH metrics AS (
  SELECT
    COUNT(*) AS total_rows,
    COUNTIF(is_match) AS matched_rows,
    ROUND(SAFE_DIVIDE(COUNTIF(is_match), COUNT(*)), 4) AS accuracy,
    0.80 AS target_threshold
  FROM
    `bqml_lab.Matrix`
)
SELECT
  CURRENT_TIMESTAMP() AS evaluated_at,
  "sample_model" AS model_name,
  "bqml_lab.Matrix" AS source_table,
  total_rows,
  matched_rows,
  accuracy,
  target_threshold,
  (accuracy < target_threshold) AS alert_triggered,
  IF(
    accuracy < target_threshold,
    FORMAT("ALERT: sample_model accuracy %.4f is below threshold %.4f", accuracy, target_threshold),
    FORMAT("OK: sample_model accuracy %.4f meets threshold %.4f", accuracy, target_threshold)
  ) AS alert_message
FROM
  metrics;
'
```
*Optional Pipeline Gate (`ASSERT`):*
```bash
bq query --use_legacy_sql=false --location=us-east1 '
DECLARE latest_acc FLOAT64;
DECLARE min_acc FLOAT64 DEFAULT 0.80;

SET latest_acc = (
  SELECT accuracy
  FROM `bqml_lab.model_eval_history`
  ORDER BY evaluated_at DESC
  LIMIT 1
);

ASSERT latest_acc >= min_acc
  AS FORMAT("Model accuracy %.4f dropped below required threshold %.4f", latest_acc, min_acc);
'
```

---

## 5. Console Inspection Procedure

1. Open the **Google Cloud Console** and select project **`white-watch-464115-t0`**.
2. Navigate to **BigQuery -> BigQuery Studio**.
3. In the left **Explorer** pane, expand `white-watch-464115-t0` -> `bqml_lab`.
4. Click any table (`train_sessions`, `eval_sessions`, `batch_predictions`, `Matrix`, `model_eval_history`) and select the **Preview** tab to inspect rows without running a query job.
5. Click `sample_model` to inspect **Details** and **Evaluation** tabs.

---

## 6. Version Control (`bqml-first-model`)

Commit and push changes from `~/bqml-first-model`:
```bash
cd ~/bqml-first-model
git status
git add .
git commit -m "Update BigQuery ML runbook and SQL pipeline scripts"
git push origin main
```

---

## 7. Troubleshooting Guide

| Symptom / Error | Root Cause | Resolution |
| :--- | :--- | :--- |
| `Access Denied` on public `US` dataset | Org policy restricts resources to `us-east1` | Use local `us-east1` staged tables (`train_sessions`, `eval_sessions`). |
| `Column name label is ambiguous` | `eval_sessions.label` collides with `predicted_label_probs.label` | Alias input `label` to `expected_label` inside the `ML.PREDICT` subquery. |
| `Permission denied (publickey)` on `git push` | `ssh-agent` missing key or `~/.ssh/config` not bound | Run `eval "$(ssh-agent -s)"`, `ssh-add ~/.ssh/id_ed25519_github`, and verify `ssh -T git@github.com`. |
| Shell command substitution error with backticks | Unescaped backticks inside double-quoted `bq query "..."` | Wrap the SQL string in single quotes `'...'` or escape backticks as `\`...\``. |

---

## 8. Decommissioning & Cleanup

Run after finishing the lab to avoid ongoing storage charges:

```bash
# 1. Inspect existing objects
bq ls --location=us-east1 bqml_lab

# 2. Delete dataset and all tables/models inside it
bq rm -r -f -d --location=us-east1 white-watch-464115-t0:bqml_lab

# 3. Verify deletion
bq ls --location=us-east1
```

Check **Cloud Storage** (`gcloud storage ls --project=white-watch-464115-t0`) to remove any temporary staging buckets if created, and review **Billing -> Reports** in the Cloud Console filtered to `white-watch-464115-t0`.
