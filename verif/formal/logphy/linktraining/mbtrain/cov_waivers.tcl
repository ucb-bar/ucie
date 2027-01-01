# Received message is read for its opcode, MsgCode, MsgSubcode and
# MsgInfo. Every other field is reserved, or used only by the Advanced
# Package, for each MBTRAIN message a Standard Package link exchanges. The
# responder side reads only MsgInfo[2:0], for apply degrade. The other reqs
# with a MsgInfo, EQ Preset and the TCKN shift, come only above 32 GT/s.
set why "Reserved fields of a received message, or ones for the Advanced\
  Package or above 32 GT/s"
cov_waive_unread MBTrainView {"rx_data} {{0 4} {14 21} {32 55}} $why
set rx {(R\.(sbMsgExchanger\.)?io_sbLaneIo|io_RSbLaneIo)_rx_bits_data(_0)?}
set resp {R\.(_sbMsgExchanger_io_resp_bits|sbMsgExchanger\.io_resp_bits(_0)?)}
foreach {side rx_read resp_read} {
  requester {{0 4} {14 21} {32 55}} {{40 55}}
  responder {{0 4} {14 21} {32 42}} {{40 42}}
} {
  set own MBTrain[string totitle $side]
  cov_waive_unread [list MBTrainSM $own SidebandMessageExchanger.*] \
    [string map [list R $side] $rx] $rx_read $why
  cov_waive_unread [list $own SidebandMessageExchanger.*] \
    [string map [list R $side] $resp] $resp_read $why
}

# Nothing reads the occupancy of the result queues
cov_waive_no_reader toggle Queue1_PhyTrainResult \
  {"dut\.(result|peer)Queue\.io_count"} "Unused queue occupancy"
# Rate codes above 32 GT/s are out of scope, so their top bit never rises
set why "Above 32 GT/s, unreachable under\
  assume_ltsm_to_mbtrain_max_rate_within_scope, which\
  link_training_sm proves as assert_ltsm_to_mbtrain_max_rate_within_scope\
  from what the register\
  block proves as assert_adapter_regs_rate_in_scope"
cov_waive Unreachable toggle {MBTrainView|MBTrainSM|MBTrainRequester} \
  {"(freq|(dut\.(requester\.)?)?(io_freqSel_bits(_0)?|currFreqSel))\[3\]"} \
  $why
cov_waive Unreachable toggle MBTrainRequester \
  {"dut\.requester\.isCurrFreqGreaterThan32"} $why
cov_waive_src Unreachable branch MBTrainRequester line \
  {\? \(isCurrFreqGreaterThan32 \? 4'h1 : 4'h2\)} $why
