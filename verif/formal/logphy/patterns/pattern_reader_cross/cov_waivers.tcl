# Device uses the verdict lines and not the reader's resp_valid, which
# pattern_reader checks
cov_waive_no_reader toggle PatternReaderCrossDevice \
  {"device\.io_engine_resp_valid(_0)?"} \
  "Port that nothing in this crossing reads"

# View port is a second name of rx_final_REG. The design uses the flop
# itself, which is checked. Only the assumptions of the checker use the port.
cov_waive Undetectable toggle PatternReaderCrossView {"rx_final"} \
  "Second name of rx_final_REG, only assumed on"
# Marks the bad samples of a verdict. No logic of the chip uses it, and coverage
# excludes the synchronizer models that it drives.
cov_waive Undetectable toggle PatternReaderCrossView {"verdict_glitch"} \
  "Drives the checker and its synchronizer models only"
