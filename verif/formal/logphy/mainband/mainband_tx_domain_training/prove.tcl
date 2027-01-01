# Rule for the LFSR burst needs a proof that the LFSR of each lane equals
# the spec LFSR. No engine finds it from the few UI that the LFSR shows, or
# through the XORs of a whole word at once. The writer is therefore first proven
# to run only in the burst that the checker expects. Each bit of a matching LFSR
# is then shown to match one cycle later, which proves the match. The UI are
# matched one at a time, as each is a separate XOR of the LFSR.
set property_clock {@(posedge clk) disable iff (rst)}
set writer dut.patternWriter
set controller dut.txController

# Build sets the Lanes and the UI in a word
set config [exec cat $elab_dir/verif_cfg_pkg.sv]
regexp {N_LANES = (\d+);} $config match lanes
regexp {SER_RATIO = (\d+);} $config match word_ui
set last_shift_bit [expr {round(log($word_ui) / log(2)) - 1}]
set lfsr_bits 23

# Proves the helpers and the rules that a pattern names, with the rules proven
# so far as assumptions
proc prove_step {pattern} {
  set rules [get_property_list -include "name *$pattern type assert"]
  if {![llength $rules]} { error "no rule is named $pattern" }
  prove -property $rules -with_proven
}

set arm_toggle pattern_cross_armToggle
set run_requested "dut.patternCross.lastServed != $arm_toggle"
set lfsr_run "$writer.inProgress && $writer.patternTypeReg == 2'd3"
assert -name h_burst_open_in_run "$property_clock
  $writer.inProgress || $run_requested && !\$changed($arm_toggle) |->
  u_fv.burst_open"
assert -name h_pattern_type_held "$property_clock $writer.inProgress |->
  $writer.patternTypeReg == pattern_cross_reqBits_patternType"
assert -name h_no_request_in_run "$property_clock $run_requested |->
  !$writer.inProgress"
foreach step {burst_open_in_run pattern_type_held no_request_in_run} {
  prove_step h_$step
}
for {set lane 0} {$lane < $lanes} {incr lane} {
  set lfsr dut.scrambler.lfsr_$lane.stateReg
  set spec_lfsr u_fv.g_spec\[$lane\].spec_state
  set seed u_fv.g_spec\[$lane\].seed_state_ui\[0\]
  assert -name h_spec_lfsr_seeded_$lane "$property_clock
    $run_requested && !\$changed($arm_toggle) |-> $spec_lfsr == $seed"
  assert -name h_run_starts_at_seed_$lane "$property_clock
    !$writer.inProgress ##1 $lfsr_run |->
    $lfsr == $seed && $spec_lfsr == $seed"
  for {set bit 0} {$bit < $lfsr_bits} {incr bit} {
    assert -name h_lfsr_bit_follows_${lane}_$bit "$property_clock
      $lfsr_run && $lfsr == $spec_lfsr ##1 $lfsr_run |->
      $lfsr\[$bit\] == $spec_lfsr\[$bit\]"
  }
  assert -name h_lfsr_matches_spec_$lane "$property_clock $lfsr_run |->
    $lfsr == $spec_lfsr"
  for {set ui 0} {$ui < $word_ui} {incr ui} {
    set index [expr {$lane * $word_ui + $ui}]
    assert -name h_lfsr_ui_matches_$index "$property_clock
      $lfsr == $spec_lfsr |->
      word_lfsr\[$index\] == u_fv.spec_lfsr_bits\[$index\]"
  }
}
foreach step {
  spec_lfsr_seeded run_starts_at_seed lfsr_bit_follows lfsr_matches_spec
  lfsr_ui_matches
} {
  prove_step h_${step}_*
}

# Map used for a word equals the map that the drivers follow. Each phase in
# which a word with Valid can occur has a separate rule.
set word_map "{$controller.io_ctrl_localTxFunctionalLanes,
  $controller.io_ctrl_negotiatedBy8, $controller.io_compose_laneReversal}"
set valid_word "u_fv.tx_word_accepted && tx_vld != '0"
set link_state u_fv.u_link.ltsm_state
set link_is_up "$link_state inside {3'd3, 3'd4}"
set trains_or_up "$link_state != 3'd0 && \$past($link_state) != 3'd0"
foreach {place condition} [list \
  run "$trains_or_up && $writer.inProgress" \
  training "$trains_or_up && !$writer.inProgress && !($link_is_up)" \
  link_up "$trains_or_up && !$writer.inProgress && $link_is_up" \
  drivers_lingering "!($trains_or_up) && u_fv.drivers_on"] {
  assert -name h_word_map_fits_in_$place "$property_clock
    $valid_word && $condition |-> $word_map == u_fv.lane_map"
}
prove_step h_word_map_fits_in_*

# Writer sends a pattern through the controller, which maps the Lanes. With
# bursts of whole words the writer carries nothing into the next word, which no
# engine finds without help. Each step has a separate rule, which are the
# carried state, the word of the writer and the map.
set aligned_run "$writer.inProgress && u_fv.bursts_word_aligned"
set lfsr_word "u_fv.pattern_word_accepted && u_fv.lfsr_burst"
assert -name h_nothing_carried "$property_clock $aligned_run |->
  $writer.burstShift == 0 && $writer.carriedUi == 0 &&
  $writer.carriedValid == 0 && !$writer.sendingTail &&
  $writer.idleCount\[$last_shift_bit:0\] == 0"
for {set lane 0} {$lane < $lanes} {incr lane} {
  set word "[expr {$lane * $word_ui}] +: $word_ui"
  set writer_data $writer.io_mbTxLaneIo_bits_data_
  set x8_source [expr {$lane < 8 ? 7 - $lane : $lane}]
  set x16_source [expr {$lanes - 1 - $lane}]
  assert -name h_no_data_carried_$lane "$property_clock $aligned_run |->
    $writer.carriedData_$lane == 0"
  assert -name h_writer_word_matches_$lane "$property_clock
    $lfsr_word && u_fv.bursts_word_aligned |->
    $writer_data$lane == (word_lfsr\[$word\] & u_fv.framed_ui_mask)"
  assert -name h_lane_mapped_$lane "$property_clock
    $lfsr_word && !$controller.io_ctrl_stuckAtLaneMask\[$lane\] |->
    tx_data\[$word\] == (!$controller.io_compose_laneReversal ?
      $writer_data$lane : $controller.io_ctrl_negotiatedBy8 ?
      $writer_data$x8_source : $writer_data$x16_source)"
}
assert -name h_stuck_mask_crossed "$property_clock u_fv.mask_settled |->
  $controller.io_ctrl_stuckAtLaneMask == ctrl_stuckAtLaneMask"

# For the rule that waits for the map to settle, which doesn't depend on the
# drivers
assert -name h_settled_map_crossed "$property_clock u_fv.map_settled |->
  $word_map == u_fv.lane_map &&
  $controller.io_ctrl_stuckAtLaneMask == ctrl_stuckAtLaneMask"
foreach step {
  h_nothing_carried h_no_data_carried_* h_writer_word_matches_*
  h_lane_mapped_* h_stuck_mask_crossed h_settled_map_crossed
  assert_mainband_tx_training_word_fits_drivers
  assert_mainband_tx_training_lfsr_word_matches_spec
  assert_mainband_tx_training_driven_pins_match_burst
  assert_mainband_tx_training_lfsr_burst_on_pins
} {
  prove_step $step
}
source [file join [file dirname [info script]] .. \
  mainband_tx_domain_training postamble.tcl]
prove -all -with_proven
