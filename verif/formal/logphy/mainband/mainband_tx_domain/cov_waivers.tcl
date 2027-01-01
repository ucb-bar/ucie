# Wiring between blocks that the conn app proves in conn.csv. The target of each
# block checks how the block uses it.
cov_waive_conn
# Training target reads what the pattern writer sends and what the crossing
# reports, so its assertions cover these taps
if {$env(VERIF_TARGET) eq "mainband_tx_domain"} {
  set taps {"(pattern_vld\[\d+\]|pattern_trk\[\d*[02468]\]|}
  append taps {pattern_(valid|ready)|dut\.patternWriter_io_mbTxLaneIo_}
  append taps {(valid_probe|bits_valid_probe\[\d+\]|}
  append taps {bits_trk_probe\[\d*[02468]\]))"}
  cov_waive Undetectable toggle {MainbandTxDomain(View)?} $taps \
    "The word of the writer at the pins, checked by\
     assert_mainband_tx_training_pattern_valid_and_track, \
     assert_mainband_tx_training_data_low_outside_active and\
     assert_mainband_tx_training_valid_low_outside_active"
  set out {"(pattern_word_out|pattern_cross_sending(_0)?|}
  append out {dut\.(patternCross_io_wordOut_probe|}
  append out {io_patternCross_sending(_0)?))"}
  cov_waive Undetectable toggle {MainbandTxDomain(View)?} $out \
    "Words in flight and their report by the crossing, checked by\
     assert_mainband_tx_training_sending_while_words_in_phy and \
     assert_mainband_tx_training_sending_ends_after_tail"
  # Training target of the other clocking has rules with these names too
  foreach r {pattern_valid_and_track data_low_outside_active \
    valid_low_outside_active sending_while_words_in_phy \
    sending_ends_after_tail} {
    cov_named_in mainband_tx_domain_training assert_mainband_tx_training_$r
  }
}
# Signals that no rule of the training target reads. The targets of the transmit
# domain fail with any of them stuck at 0 or at 1.
if {$env(VERIF_TARGET) eq "mainband_tx_domain_training"} {
  set held {"(word_track|trdy_open|scr_step|pl_trdy|ctrl_stallDrain(_0)?|}
  append held {scr_reset|dut\.(_txController_io_rdi_plTrdy|io_rdi_plTrdy(_0)?|}
  append held {txController_io_ctrl_txTrackPattern_probe|}
  append held {scrambler_io_(increment|resetLfsr)_0_probe|}
  append held {io_trdyOpen(_0)?|io_ctrl_stallDrain(_0)?))"}
  cov_waive Undetectable toggle {MainbandTxDomain(View)?} $held \
    "Track, the controls of the scrambler and pl_trdy, checked by\
     assert_mainband_tx_domain_no_lfsr_reset_in_active, \
     assert_mainband_tx_domain_track_runs_while_requested,\
     assert_mainband_tx_domain_track_in_phase,\
     assert_mainband_tx_domain_lfsr_matches_spec, \
     assert_mainband_tx_domain_no_extra_data,\
     assert_mainband_tx_domain_byte_arrives, \
     assert_mainband_tx_trdy_without_offer and \
     assert_mainband_tx_trdy_only_in_active_or_drain"
  # Track level and the flop that marks its start. No rule of this target
  # reads Track, and the transmit domain target fails with any of them stuck.
  set why "Track's level and its start, checked in the transmit domain by\
    assert_mainband_tx_domain_track_rest_level_alternates"
  cov_waive Undetectable toggle {MainbandTxDomain(View)?} \
    {dut\.(trackSent|trackWasSent|trackLevel)"} $why
  foreach kind {branch statement} {
    cov_waive_src Undetectable $kind MainbandTxDomain stmt \
      {(trackWasSent|trackLevel) <=} $why
  }
  # Separate clock domain target proves rules with these names too, so each
  # is required of the target whose faults it covers
  foreach r {no_lfsr_reset_in_active track_runs_while_requested \
    track_in_phase lfsr_matches_spec
      no_extra_data byte_arrives track_rest_level_alternates} {
    cov_named_in mainband_tx_domain assert_mainband_tx_domain_$r
  }
}
