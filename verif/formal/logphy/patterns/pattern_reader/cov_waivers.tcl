# These registers hold the position in the pattern at which a word starts. If a
# word holds whole periods of both patterns, the position stays 0, as the two
# assertions prove, so these registers and their next values never change a
# compare. A build with a narrower word lacks
# `assert_pattern_reader_id_phase_stays_zero`, so the waivers fail there and the
# registers have to be covered.
set why "The word's place in its pattern, held at 0 by\
  assert_pattern_reader_valtrain_phase_stays_zero and\
  assert_pattern_reader_id_phase_stays_zero"
cov_waive_src Undetectable statement PatternReader stmt \
  {^\s*(validPhase|perLaneIdPhase)(Reg|Pipe) <=} $why
# Bits 2:0 of the UI in the first word
cov_waive Unreachable toggle {PatternReader(View)?} \
  {"(dut\.)?(grid_first_ui|io_testGrid_firstWordUi(_0)?)\[[012]\]"} \
  "The words start on the grid of 8 UI, which assert_rx_test_first_word_is_whole_groups proves"
# Request's length is rounded down to whole groups of 8 UI
set grid {"dut\.(sent\[[1-7]\]|}
append grid {(uiInShortWord|patternUiReg|patternUiE)\[[012]\])"}
cov_waive Unreachable toggle {PatternReader(View)?} $grid \
  "Request lengths are whole groups of 8 UI under \
  assume_pattern_reader_request_length_is_whole_groups, which\
   every client asserts as assert_pattern_reader_request_length_is_whole_groups"

# Every client has to prove this rule. Without the names of the targets, the
# proof of one client would count for all of them.
foreach t {d2c_engines link_training_sm mbinit} {
  cov_named_in $t assert_pattern_reader_request_length_is_whole_groups
}
