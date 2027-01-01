# Received message is read for its opcode, MsgCode and MsgSubcode, and then
# for the fields that the engine uses:
# - Requester of a Tx test reads the Valid bit, the cumulative bit and 16
#   Lanes of the results resp
# - Requester of the Rx sweep reads the edges of the remote
# - Responder whose Receiver compares reads the Rx Compare Setup of the start
#   req, and the mode, Burst Count and Idle Count of the pattern
# - Responder of the Rx point test reads the clock phase
# - Responder of the Rx sweep reads the comparison mode and the results of
#   the remote
# - Both Rx responders send the pattern, so they read its mode and counts too
#
# The rest of the setup is for the remote. In a Tx test that is the clock
# phase, which is only informative, and in an Rx test how to compare. Valid
# Pattern has one value. All else is reserved, routing or parity, or a Lane
# above 16. The number of bursts is not excluded, as a Receiver may ignore it
# only in regular operation.
#
# Exchanger matches the header on the received word and passes a copy to
# the engine, which reads only the payload of the copy. The two Rx requesters
# read no copy, and the sweep takes the edges from its own port.
set why "Fields of a received D2C message that this engine doesn't use"
set hdr {{0 4} {14 21} {32 39}}
foreach {e mod pay} [list \
    txpt TxD2CPointTestRequester {{44 45} {64 79}} \
    txew TxD2CEyeWidthSweepRequester {{44 45} {64 79}} \
    rxpt RxD2CPointTestRequester {} \
    rxew RxD2CEyeWidthSweepRequester {} \
    txptr TxD2CPointTestResponder {{40 55} {64 66} {74 123}} \
    txewr TxD2CEyeWidthSweepResponder {{40 55} {64 66} {74 123}} \
    rxptr RxD2CPointTestResponder {{64 66} {70 122}} \
    rxewr RxD2CEyeWidthSweepResponder {{44 45} {64 123}}] {
  set port $pay
  if {$e eq "rxew"} { set port {{64 79}} }
  cov_waive_unread [list D2CEnginesView $mod] \
    "\"(${e}_sbLaneIo_rx_bits_data|${e}Dut\\.io_sbLaneIo_rx_bits_data)(_0)?" \
    [concat $hdr $port] $why
  # Lane of an exchanger also carries the payload from which the copy is
  # made
  cov_waive_unread SidebandMessageExchanger.* \
    "\"${e}Dut\\.sbMsgExchanger\\.io_sbLaneIo_rx_bits_data(_0)?" [concat $hdr \
    $pay] $why
  set copy "\"${e}Dut\\.(_sbMsgExchanger_io_resp_bits"
  append copy {|sbMsgExchanger\.io_resp_bits)(_0)?}
  if {$e ni {rxpt rxew}} {
    cov_waive_unread [list SidebandMessageExchanger.* $mod] $copy $pay $why
  }
}
# Upper half of that copy has a second name in the Tx responders. The
# Comparison Mode, bit 59 of that half, is read under the first name.
foreach {e mod} {txptr TxD2CPointTestResponder
                 txewr TxD2CEyeWidthSweepResponder} {
  cov_waive_unread $mod "\"${e}Dut\\.reqData" {{0 2} {10 58}} \
    "$why, under its second name"
}
