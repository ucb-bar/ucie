# Pointers are proven first, as the rules on the data and the distance
# depend on them
prove -property [join {
      .*assert_record_queue_inv_distance_grows_until_reported(:.*)?
      .*assert_record_queue_inv_overflow_already_reported(:.*)?
      .*assert_record_queue_inv_pointers_match_counts(:.*)?
      .*assert_record_queue_inv_pointers_ordered(:.*)?
      .*assert_record_queue_inv_read(:.*)?
      .*assert_record_queue_inv_read_count_near_synchronized_write(:.*)?
      .*assert_record_queue_inv_read_lag_bounded(:.*)?
      .*assert_record_queue_inv_shown_distance_after_loss(:.*)?
      .*assert_record_queue_inv_synchronized_bits_old_or_new(:.*)?
      .*assert_record_queue_inv_synchronized_pointer_is_old_or_new(:.*)?
      .*assert_record_queue_inv_unreported_distance_below_20(:.*)?
      .*assert_record_queue_inv_write(:.*)?
      .*assert_record_queue_inv_write_count_bounded_by_edges(:.*)?
      .*assert_record_queue_inv_writes_per_stage_within_edges(:.*)?} |] \
  -regexp -engine_mode {Hp Mp} -time_limit 40m
prove -all -with_proven -engine_mode {Hp Mp Bm} -time_limit 80m
