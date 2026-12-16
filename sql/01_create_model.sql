CREATE OR REPLACE MODEL `bqml_lab.sample_model`
OPTIONS (
  model_type = 'logistic_reg',
  input_label_cols = ['label']
) AS
SELECT
  label,
  os,
  is_mobile,
  country,
  pageviews
FROM
  `bqml_lab.train_sessions`;
