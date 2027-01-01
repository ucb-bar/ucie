# Finds a trace into each timer's wait that holds its inputs for 24 clocks and
# then ends. With both limits at 0 no count can end the wait. replay.sh uses
# this instead of prove.tcl, after the part of prove.tcl that sets the
# assumptions of the waits.
assume -name steady_limits \
  {@(posedge clk) handshakeTimeout == 0 && linkErrorMin == 0}
set req dut.rdiStateMachine.requester
# replay.sh sets `inputs` to the design's input ports ahead of this file
set ins {}
foreach s $inputs { lappend ins "\$stable($s)" }
set still [join $ins " && "]
# Local request is sent and its response has not arrived
set out "($req.substateReg != 2'd0 && $req.sbMsgExchanger.msgSent &&\
  !($req.substateReg == 2'd1 && $req.pendingKindReg == 3'd5) &&\
  !$req.sbMsgExchanger.msgReceived)"
foreach {n run count} [list \
  stall "(rdi_plStallReq != rdi_lpStallAck)" \
    dut.stallRequester.io_ctrl_timedOut_cycles \
  clock "(rdi_plClkReq != rdi_lpClkAck)" dut.clockRequester.timedOut_cycles \
  linkerror "(rdi_plStateSts == 4'ha)" \
    dut.rdiStateMachine.linkErrorResidencyDone_cycles \
  request $out $req.requestExpired_cycles \
  drain dut.draining dut.drainExpired_cycles] {
  cover -name hold_$n "@(posedge clk) disable iff (dom_rst) $run ##1\
    ($run && $still && $count != 0)\[*24\] ##1 1 ##\[0:20\]\
    ($count == 0 && !dom_rst)"
}
set l [get_property_list -include {type cover name
  {*hold_stall *hold_clock *hold_linkerror *hold_request *hold_drain}}]
prove -property $l -time_limit 20m
foreach p $l {
  puts "HOLD [get_status $p] $p"
  if {[get_status $p] eq "covered"} {
    visualize -property $p -new_window
    visualize -save -vcd [regsub {.*(::|\.)} $p {}].vcd -force
  }
}
exit -force
