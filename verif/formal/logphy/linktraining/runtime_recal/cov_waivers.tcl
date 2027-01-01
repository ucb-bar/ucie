# Req is identified by its opcode, MsgCode and MsgSubcode. The adjust req also
# gives a delay and its direction, which a Transmitter may use but does not have
# to. The local Transmitter cannot adjust and always answers Drift not
# Compensated, which assert_runtime_recal_adjust_resp_not_compensated checks.
# The rest is reserved, routing or parity.
set read {{0 4} {14 21} {32 39}}
set why "Reserved bits, and the delay of an adjust req that is answered with\
  Drift not Compensated, assert_runtime_recal_adjust_resp_not_compensated"
cov_waive_unread RuntimeRecalView {"rx_data} $read $why
cov_waive_unread {RuntimeRecalResponder SidebandMessageExchanger.*} \
  {rx_bits_data(_0)?} $read $why
