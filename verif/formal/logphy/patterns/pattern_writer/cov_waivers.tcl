# Mask of a burst's last word uses the low 32 bits of the shifter
cov_waive_no_reader toggle PatternWriter \
  {"dut\._shiftedOut_T_1\[(3[2-9]|[45]\d|6[0-2])\]"} \
  "Upper bits of a shifter, which the mask doesn't use"
cov_waive_empty PatternWriter
