# Last group of a transfer always arrives in the word that completes it.
# assert_mainband_rx_controller_last_group_not_stored proves that bytes 60 to 63
# of every transfer with pl_valid come from that word. The stored values of
# these bytes are therefore visible only while pl_valid is low, when pl_data has
# no meaning. Chisel numbers the srcs_next terms that feed the store, so their
# names are read from the RTL.
set fh [open $elab_dir/rtl/MainbandRxController.sv]
set next [lsort -unique [regexp -all -inline \
  {srcs_\d+_2_6[0-3] = srcs_\d+_1_6[0-3] \| (srcs_next_\d+)} [read $fh]]]
close $fh
set next [lsearch -all -inline $next srcs_next_*]
set why "The last group's store, which assert_mainband_rx_controller_last_group_not_stored shows no\
  transfer takes a byte from"
set last "(rxDataAccum_6\[0-3\]|[join $next |])"
cov_waive Undetectable toggle MainbandRxController \
  "\"dut\\.$last\[\\\[\"\]" $why
# Wires that load the stored bytes. They determine when a byte is written
# and from which Lane, but select no byte of pl_data. Whether the tool counts
# them as checked depends on which proof it finds first, so a run may have
# nothing to waive here.
foreach type {toggle branch statement} {
  cov_waive {Undetectable Checked} $type MainbandRxController \
    {srcs_\d+_2_6[0-3]} $why
}

# Targets of both clockings prove the rule, so each run checks its own
# result
cov_named_in $env(VERIF_TARGET) assert_mainband_rx_controller_last_group_not_stored
