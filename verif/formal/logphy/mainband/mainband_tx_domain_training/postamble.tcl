# Rules on the pins count a postamble in UI, and the design counts elapsed
# groups of 8 UI. One bound keeps the design from running the clock longer than
# the rules allow, and the other from stopping it sooner. With the drivers off
# the design may still have a pending postamble of an abandoned training. RESET
# stops the writer, after which none is pending.
set ck {@(posedge clk) disable iff (rst)}
set w dut.patternWriter
set cw dut.clockWaveform
set gap $cw.gapPostambleWords
set word "13'(verif_cfg_pkg::SER_RATIO)"
set need "(|$gap ? 13'($gap) * $word : (ctrl_quarterRate ? 13'd32 : 13'd16))"
set gone "(13'($cw.idleGroupCtr) * 13'd8)"
set in_burst "$w.inProgress && $w.patternTypeReg != 2'd0"
set owes "!($in_burst) && $gone < $need"
set cut_short "u_fv.valid_seen_q && !u_fv.rules_suspended &&\
  u_fv.ui_since_valid < u_fv.owed_postamble_ui"
# Last word of the burst starts both counts. It has no Valid if only the low
# end of a frame remains for it.
assert -name h_last "$ck $in_burst ##1 !$w.inProgress |->
  \$past(u_fv.pattern_word_accepted || $w.io_stop)"
assert -name h_dropped "$ck !u_fv.u_link.pattern_seen |->
  !$w.inProgress && $gone >= $word * 13'd31 && !$cw.restartOwed"
# By LINKINIT a word with Valid has been sent
assert -name h_sent "$ck !u_fv.drivers_off && u_fv.u_link.valid_pattern_seen &&
  !u_fv.burst_open |-> u_fv.valid_seen_q"
assert -name h_gap "$ck !u_fv.drivers_off && ($owes ||\
  $in_burst && u_fv.valid_seen_q) |->
  $need <= 13'(u_fv.gap_max_postamble_ui > u_fv.spec_postamble_ui ?\
  u_fv.gap_max_postamble_ui : u_fv.spec_postamble_ui)"
assert -name h_left "$ck !u_fv.drivers_off && $owes |->
  $need - $gone <= 13'(u_fv.postamble_ui_left)"
# Remaining postamble is sent before the rate may change
assert -name h_owed "$ck !u_fv.drivers_off && $owes |->
  $need - $gone <= 13'(u_fv.max_postamble_pending_ui) || u_fv.may_be_active"
assert -name h_long "$ck $cut_short |-> $cw.everTransmitted &&
  $need >= 13'(u_fv.owed_postamble_ui) && $gone <= 13'(u_fv.ui_since_valid)"
assert -name h_phase "$ck $cut_short |->
  !u_fv.clkp_one_ui_ago && u_fv.clkp_two_ui_ago == !ctrl_quarterRate"
# Level that keeps the drivers on follows the design's count of the words in
# the PHY, and the rule on the pins follows the checker's count. The count of a
# postamble also holds if training was abandoned during a burst.
set pc dut.patternCross
set tail "u_fv.valid_seen_q && !u_fv.drivers_off &&\
  u_fv.ui_since_valid < u_fv.owed_postamble_ui"
set phy_words "8'(verif_cfg_pkg::TX_WORDS_IN_PHY)"
assert -name h_tail_ran "$ck $tail |-> $cw.everTransmitted"
assert -name h_tail_need "$ck $tail |-> $need >= 13'(u_fv.owed_postamble_ui)"
assert -name h_tail_gone "$ck $tail |-> $gone <= 13'(u_fv.ui_since_valid)"
assert -name h_from "$ck !u_fv.drivers_off && u_fv.tail_of_pattern_q |->\
  u_fv.valid_seen_q"
set part "u_fv.pattern_part_out && !u_fv.drivers_off"
set with_valid "u_fv.pattern_word_accepted && u_fv.tx_vld != '0"
assert -name h_out_burst "$ck $part && $with_valid |-> $pc.io_wordOut"
assert -name h_out_tail "$ck $part && !($with_valid) |-> $pc.io_wordOut"
assert -name h_in_phy "$ck !u_fv.drivers_off &&\
  u_fv.words_since_pattern_part < $phy_words |->
  $pc.sending && 8'($pc.wordsLeft) >= $phy_words - 8'd1 -\
  u_fv.words_since_pattern_part"
foreach h {h_last h_dropped h_sent h_gap h_left h_owed h_long h_phase
           h_tail_ran h_tail_need h_tail_gone h_from h_out_burst h_out_tail
           h_in_phy} {
  prove -property [get_property_list -include "name $h type assert"] \
    -with_proven
}
