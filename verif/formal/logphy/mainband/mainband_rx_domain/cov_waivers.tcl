# Wiring between blocks that the conn app proves in conn.csv. The target of each
# block checks how the block uses it. pl_data has no meaning without pl_valid,
# and the reader accepts a word only with the strobe under which its rows are
# proven.
set framed {controller_to_rdi_valid aligner_to_reader_valid}
for {set l 0} {$l < 16} {incr l} { lappend framed aligner_to_reader_$l }
cov_waive_conn $framed
# Only the separate clock build checks whether the receive clock is parked
if {$env(VERIF_TARGET) eq "mainband_rx_domain"} {
  cov_waive_no_reader toggle {MainbandRxDomain(View)?} \
    {"(dut\.io_)?ctrl_activeParked(_0)?"} "Not used in the single clock build"
}
