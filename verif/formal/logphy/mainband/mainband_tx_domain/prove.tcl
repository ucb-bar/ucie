# Scrambler rules need a proof that the LFSR of each lane equals the spec
# LFSR. No engine finds it from the few UI that the LFSR shows, or through the
# XORs of a whole word at once. The step count is therefore proven first, and
# that the writer doesn't use the scrambler from the reset at LINKINIT on. Each
# bit of a matching LFSR is then shown to match one cycle later, which proves
# the match. The UI are matched one at a time, as each is a separate XOR of the
# LFSR.
set ck {@(posedge clk) disable iff (rst)}

# Build sets the Lanes and the UI in a word
set config [exec cat $elab_dir/verif_cfg_pkg.sv]
regexp {N_LANES = (\d+);} $config match lanes
regexp {SER_RATIO = (\d+);} $config match word_ui

set w dut.patternWriter
set arm pattern_cross_armToggle
set asked "dut.patternCross.lastServed != $arm"
assert -name h_step "$ck u_fv.data_groups_sent ==
  (scr_step && word_active ? u_fv.GROUPS_PER_WORD : 0)"
assert -name h_open "$ck $w.inProgress || $asked && !\$changed($arm) |->
  u_fv.burst_open"
assert -name h_quiet "$ck u_fv.spec_lfsr_seeded |->
  !$w.inProgress && (!($asked) || \$changed($arm))"
assert -name h_live "$ck word_active |-> u_fv.spec_lfsr_seeded"
prove -property [get_property_list -include {name *h_* type assert}]
set live u_fv.spec_lfsr_seeded
for {set l 0} {$l < $lanes} {incr l} {
  set s dut.scrambler.lfsr_$l.stateReg
  set spec_state u_fv.g_spec\[$l\].spec_state
  for {set b 0} {$b < 23} {incr b} {
    assert -name h_next_${l}_$b "$ck $live && $s == $spec_state |=>
      !$live || $s\[$b\] == $spec_state\[$b\]"
  }
  assert -name h_first_$l "$ck !$live ##1 $live |-> $s == $spec_state"
  assert -name h_scr_$l "$ck $live |-> $s == $spec_state"
  for {set u 0} {$u < $word_ui} {incr u} {
    set i [expr {$l * $word_ui + $u}]
    assert -name h_ui_$i "$ck $s == $spec_state |-> word_lfsr\[$i\] ==
      u_fv.spec_lfsr_bits\[$i\]"
  }
}
foreach h {h_first h_next h_scr h_ui} {
  prove -property [get_property_list -include "name *${h}_* type assert"] \
    -with_proven
}
# Tracked byte belongs to a transfer that the Adapter still offers, the
# controller's beat count gives the beats already sent, and the lane map holds
# during the transfer. An offer first made as Active ends can lapse when the
# domain gate closes. None of it is accepted then, and the gate stays closed
# until the domain clears.
set c dut.txController
set sent "(16'($c.txBeatCtr) * 16'(u_fv.GROUPS_PER_WORD))"
set all "(16'(verif_cfg_pkg::N_BYTES) >> u_fv.log2_active_lanes)"
assert -name h_map "$ck word_active && !u_fv.drivers_off |->
  $c.io_ctrl_localTxFunctionalLanes == ctrl_localTxFunctionalLanes &&
  $c.io_ctrl_negotiatedBy8 == ctrl_negotiatedBy8 &&
  $c.io_compose_laneReversal == ctrl_laneReversal"
assert -name h_shut "$ck word_active && !trdy_open |->
  u_fv.data_groups_sent == '0 && !pl_trdy"
assert -name h_wait "$ck u_fv.offer_seen_q && !u_fv.transfer_dropped &&\
  trdy_open |->
  u_fv.offer"
assert -name h_first "$ck word_active && !u_fv.drivers_off &&\
  !u_fv.offer_seen_q &&
  trdy_open |-> u_fv.groups_pending_q == '0 && $c.txBeatCtr == '0 &&\
  !u_fv.tracking_q"
assert -name h_beat "$ck u_fv.offer_seen_q && !u_fv.transfer_dropped |->
  $sent < $all && u_fv.groups_pending_q == $all - $sent"
assert -name h_arm "$ck u_fv.tracking_q && !u_fv.transfer_dropped &&\
  trdy_open |->
  u_fv.offer_seen_q && u_fv.tracked_byte_q ==\
  lp_data\[8*u_fv.tracked_byte_index +: 8\] &&
  u_fv.groups_ahead_q + $sent == 16'(u_fv.tracked_byte_index >>\
  u_fv.log2_active_lanes)"
foreach h {h_map h_shut h_wait h_first h_beat h_arm} {
  prove -property [get_property_list -include "name *$h type assert"] \
    -with_proven
}
prove -all -with_proven
