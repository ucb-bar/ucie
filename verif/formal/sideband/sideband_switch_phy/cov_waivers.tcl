# Adapter's register block needs these two signals. The Physical Layer has
# no such block.
cov_waive_no_reader toggle SidebandSwitch \
  {"(io_currLayer_toFromUpper|_arbiterToCurrLayer_io_chosen)"} \
  "Only the Adapter uses the side that a packet came from"
cov_waive_no_reader toggle SidebandSwitch \
  {"(upperRegRequest|io_upperLayer_requestToCurr)"} \
  "Only the Adapter uses the flag of a request from above"
cov_waive_no_reader toggle ResetRRArbiter {\.io_chosen"} \
  "Output that this switch leaves open"
# Adapter can't send requests to the Physical Layer over RDI in this build,
# so that side of the arbiter is tied off
cov_waive_no_reader toggle ResetRRArbiter \
  {"arbiterToCurrLayer\.(io_in_0_ready(_0)?|ctrl_2)"} \
  "The ready of a side that is tied off"
# With one side an arbiter has nothing to remember
set why "Only the Link sends to the Physical Layer, and a packet that waits for\
  nothing but its port, by assert_sideband_switch_waits_only_for_own_port,\
  leaves the arbiter's turn without effect"
foreach type {toggle branch statement} {
  cov_waive Undetectable $type ResetRRArbiter \
    {arbiterToCurrLayer\.(ctrl_validMask_grantMask_|clock|reset)} $why
}

# The other switches prove a rule with the same name, so this one names its own
# target
cov_named_in sideband_switch_phy assert_sideband_switch_waits_only_for_own_port
