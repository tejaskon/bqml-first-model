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
