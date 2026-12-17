# A runaway macro, even one hiding inside `try`, must be interrupted.
(forever
  (try (do (var i 0) (forever (++ i)))
    ([err] nil)))
