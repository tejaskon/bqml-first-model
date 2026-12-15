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
        IFNULL(device.operatingSystem, '') AS os,
        device.isMobile AS is_mobile,
        IFNULL(geoNetwork.country, '') AS country,
        IFNULL(totals.pageviews, 0) AS pageviews
      FROM
        `bigquery-public-data.google_analytics_sample.ga_sessions_*`
      WHERE
        _TABLE_SUFFIX BETWEEN '20170701' AND '20170801'
    )
  ),
  UNNEST(predicted_label_probs) AS prob
WHERE
  prob.label = 1;
