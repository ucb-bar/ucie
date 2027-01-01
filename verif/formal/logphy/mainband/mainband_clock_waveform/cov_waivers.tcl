# Idle count saturates at 128 and a word adds at most 4, so the sums derived
# from it stay below 256 and their top bit is never set.
cov_waive Unreachable toggle MainbandClockWaveform \
  {"dut\.(idleGroupsBefore_[1-4]\[8\]|_GEN_[123]2\[11\])"} \
  "Top bit of a count held at 128, can't be reached"
