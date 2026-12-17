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
