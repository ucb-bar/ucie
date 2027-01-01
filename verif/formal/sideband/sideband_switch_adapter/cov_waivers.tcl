cov_waive_no_reader toggle ResetRRArbiter \
  {"arbiterTo(Upper|Lower)Layer\.io_chosen"} \
  "Output that this switch leaves open"
# There is no path from RDI up to FDI or from FDI down to RDI, so these sides of
# the arbiters are tied off
cov_waive_no_reader toggle ResetRRArbiter \
  {"arbiterTo(Upper|Lower)Layer\.(io_in_0_ready(_0)?|ctrl_2)"} \
  "The ready of a side that is tied off"
# With one side an arbiter has nothing to remember
set why "Only the Adapter sends to FDI and to RDI, and a packet that waits for\
  nothing but its port, by assert_sideband_switch_waits_only_for_own_port,\
  leaves the arbiter's turn without effect"
foreach type {toggle branch statement} {
  cov_waive Undetectable $type ResetRRArbiter \
    {arbiterTo(Upper|Lower)Layer\.(ctrl_validMask_grantMask_|clock|reset)} $why
}
cov_waive_no_reader toggle SidebandSwitch \
  {"upperToLower_(message|completion|srcid|senderDefined)} \
  "The type of a packet from FDI matters only for a path down to RDI, and this switch has none"

# The other switches prove a rule with the same name, so this one names its own
# target
cov_named_in sideband_switch_adapter assert_sideband_switch_waits_only_for_own_port
