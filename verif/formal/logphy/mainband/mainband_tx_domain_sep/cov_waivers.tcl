# Wiring between blocks, and through the Sync3 stages of this build, that the
# conn app proves in conn.csv
cov_waive_conn
# Training target reads what the pattern writer sends and what the crossing
# reports, so its assertions cover these taps
if {$env(VERIF_TARGET) in {mainband_tx_domain_sep mainband_tx_domain_trdy}} {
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
    cov_named_in mainband_tx_domain_training_sep assert_mainband_tx_training_$r
  }
}
