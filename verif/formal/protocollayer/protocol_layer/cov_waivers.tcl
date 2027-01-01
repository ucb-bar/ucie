source $verif_root/formal/protocollayer/config_and_status_waivers.tcl

# With one clock the crossings are plain wires, so nothing uses the clocks and
# resets of the data side
cov_waive_no_reader toggle ProtocolLayer {"dut\.io_clkRst_[rt]xDiv} \
  "With one clock this clock or reset isn't used"
cov_waive_no_reader toggle ProtocolLayerView \
  {"_clkRst_resets_io_out_[rt]xDivClk"} "With one clock this clock isn't used"
cov_waive_no_reader toggle MainbandResets {"clkRst_resets\.} \
  "With one clock this clock isn't used"
cov_waive_no_reader toggle SettledLevel {"dut\.\w+\.io_dst(Clock|Reset)} \
  "With one clock the crossing is a wire"
cov_waive_no_reader toggle EventCrossing {"dut\.\w+\.io_src(Clock|Reset)} \
  "With one clock the crossing is a wire"

