# FDI leaves LinkError. The state lasts at least 256 clocks, which is too deep
# for one search. A reset would end LinkError too, but no step contains one. The
# count restarts at 0 after a reset, so a step of 16 clocks couldn't reach the
# next count, and after the last count a new LinkError takes 256 clocks again.
source $verif_root/formal/flow/walk.tcl
source $verif_root/formal/flow/reach.tcl
set fsm dut.linkManager.fsm
set at "@(posedge clk) disable iff (dom_rst)"
set in_error "$at fdi_plStateSts == 4'ha"
set steps [list "$at rdi_plStateSts == 4'ha" $in_error]
for {set clocks 16} {$clocks < 255} {incr clocks 16} {
  lappend steps "$in_error && $fsm.linkErrorCount == 8'd$clocks"
}
lappend steps "$in_error && $fsm.linkErrorCount == 8'd255 && \
  !fdi_lpLinkError && !$fsm.rdiLpLinkErrorReg"
lappend steps "$in_error && $fsm.linkErrorActiveReqPendingReg"
lappend steps "$in_error && rdi_plStateSts == 4'h0"
walk leaves_linkerror $steps \
  *u_fdi_state.*assert_fdi_state_linkerror_held_while_requested* 15m
# RDI passes through Active while FDI is still in LinkError. RDI has to be back
# in Reset for the time that `pl_inband_pres` stays low between two Links. With
# separate clocks a step takes many minutes unless the other inputs are quiet.
# Only `pl_clk_req` stays free, as RDI has to request the clock before a new
# status.
set back "$at $fsm.stateReg == 4'ha && $fsm.rdiResetSeenReg && \
  rdi_plStateSts == 4'h0"
set steps [list "$at rdi_plStateSts == 4'ha" "$at $fsm.stateReg == 4'ha" $back]
for {set clocks 32} {$clocks <= 1024} {incr clocks 32} {
  lappend steps "$back && u_rdi_phy.inband_pres_low_cycles == 11'd$clocks"
}
lappend steps "$back && u_rdi_phy.phyinrecenter" \
  "$back && rdi_plInbandPres && u_rdi_phy.inband_pres_is_new"
set quiet {}
foreach pin {fdi_lpIrdy fdi_lpWakeReq fdi_lpCfgVld fdi_lpCfgCrd rdi_plValid
    rdi_plError rdi_plStallReq rdi_plCfgVld rdi_plCfgCrd
    regs_mailboxSideband_req_valid regs_sidebandRegTarget_resp_valid} {
  lappend quiet "rst || !$pin"
}
reach up_in_error \
  *assert_flit_gates_inv_no_parity_message_in_linkerror_after_reset:precondition* \
  $quiet 15m $steps
# The remote requests LinkReset while RDI still trains. The request waits until
# RDI is in Active, and FDI enters LinkReset directly from Reset.
set asked "$at dut.linkManager.responder.reqLinkResetRcvd"
walk request_waits [list "$asked && rdi_plStateSts == 4'h0" \
  "$asked && rdi_plStateSts == 4'h0 && rdi_plInbandPres" \
  "$asked && rdi_plStateSts == 4'h1 && fdi_plStateSts == 4'h0" \
  "$at rdi_plStateSts == 4'h1 && fdi_plStateSts == 4'h9 && \
    \$past(fdi_plStateSts) == 4'h0"] *request_waits_4 15m
