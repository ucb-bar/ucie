# Nothing is above the Protocol Layer. Its port for a user's packets is not
# connected, so the build ties the switch's upper side off.
set above "The path to a user above the Protocol Layer, which is not connected"
cov_waive_no_reader toggle SidebandSwitch \
  {"io_upperLayer_(to_bits|from_ready)} \
  $above
cov_waive_no_reader toggle ResetRRArbiter \
  {"arbiterToUpperLayer\.io_(in_0|in_1|out)_bits} $above
# In this build the arbiter's ready for that side is no longer a port
set here sideband_switch_protocol
cov_waive_no_reader toggle ResetRRArbiter \
  {"arbiterTo(Curr|Lower)Layer\.(io_in_0_ready(_0)?|ctrl_2)"} \
  "The ready of a side that is tied off" $here
cov_waive_no_reader toggle SidebandSwitch \
  {"lower(Opcode|Undefined_\w+|Dst|RegRequest|Completion|Undefined)[\["]} \
  "The type of a packet from FDI doesn't matter, as all go to the Protocol Layer"
# With one side an arbiter has nothing to remember
set why "One side sends to each port, and a packet that waits for nothing but\
  its port, by assert_sideband_switch_waits_only_for_own_port, leaves the\
  arbiter's turn without effect"
foreach type {toggle branch statement} {
  cov_waive Undetectable $type ResetRRArbiter \
    {arbiterTo(Curr|Lower)Layer\.(ctrl_validMask_grantMask_|clock|reset)} $why
}
foreach type {branch statement} {
  cov_waive_no_reader $type ResetRRArbiter {arbiterToUpperLayer\.reset} \
    $above $here
}
cov_waive_no_reader toggle ResetRRArbiter {"arbiterToUpperLayer\.clock"} \
  $above $here

# The other switches prove a rule with the same name, so this one names its own
# target
cov_named_in sideband_switch_protocol assert_sideband_switch_waits_only_for_own_port
