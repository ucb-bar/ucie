# DefaultTuner skips every operation and completes each phase request and
# calibration in the cycle of the request. The tuner therefore reads only those
# two inputs of its port. The other inputs are checked at the trainer's port by
# assert_trainer_status_equal_on_both_sides and
# assert_trainer_fifo_results_in_order.
set unread {"tuner\.io_(active|substate|speed|residencyLeft|waitingForJob}
append unread {|jobBusy|sweepWaiting|job_ready|phaseReq_bits|txHold|rxHold}
append unread {|remoteEdges_\w+|remoteSwing_\w+|result_(valid|bits_\w+)}
append unread {|fifoLevel|refused|overflow)(_0)?(\[\d+\])?"}
cov_waive_no_reader toggle DefaultTuner $unread \
  "Input that the default tuner doesn't read, checked at the port of the trainer"
# Pointers of a FIFO with a power of two depth wrap without extra logic
cov_waive_no_reader toggle Queue8_PhyTrainResultEntry \
  {"trainer\.fifo\.wrap(_1)?"} "Wire without a reader"
cov_waive_no_reader toggle ram_8x26 {"trainer\.fifo\.ram_ext\.R0_clk"} \
  "Unused read clock of a RAM with asynchronous read"
