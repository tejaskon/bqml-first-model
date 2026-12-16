CREATE OR REPLACE TABLE `bqml_lab.batch_predictions` AS
SELECT
  fullVisitorId,
  visitId,
  country,
  os,
  predicted_label,
  prob.prob AS predicted_transaction_prob
FROM
  ML.PREDICT(
    MODEL `bqml_lab.sample_model`,
    (
      SELECT
        fullVisitorId,
        visitId,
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
  prob.label = 1;
