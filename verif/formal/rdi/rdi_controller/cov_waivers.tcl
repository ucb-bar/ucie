# Received message is read for its opcode, MsgCode, MsgSubcode and
# MsgInfo, the stall encoding. Every other field is reserved in a
# LinkMgmt.RDI message, and the responder side reads no MsgInfo.
set mods {RDIController RDIStateMachine SidebandMessageExchanger.*}
set why "Reserved fields of a received LinkMgmt.RDI message"
set all {{0 4} {14 21} {32 55}}
cov_waive_unread {RdiControllerView RDIController} \
  {"(dut\.io_)?sbLaneIo_rx_bits_data(_0)?} $all $why
set rx {(R(SbLane|SbLaneIo)|R\.(sbMsgExchanger\.)?io_sbLaneIo)}
append rx {_rx_bits_data(_0)?}
foreach {side rx_read} {requester {{0 4} {14 21} {32 55}}
                        responder {{0 4} {14 21} {32 39}}} {
  set m [list RDIController RDIStateMachine \
           RDIStateMachine[string totitle $side]]
  cov_waive_unread $m [string map [list R $side] $rx] $rx_read $why
  # Exchanger ignores MsgInfo, and the requester reads it directly from the
  # lane
  cov_waive_unread SidebandMessageExchanger.* [string map [list R $side] $rx] \
    {{0 4} {14 21} {32 39}} $why
}
# Target register's hold
cov_waive_empty RDIStateMachineResponder
