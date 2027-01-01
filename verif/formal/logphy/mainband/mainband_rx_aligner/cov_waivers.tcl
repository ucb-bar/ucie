# Bring-up status that no logic reads. The receive domain leaves the port open,
# so the port is missing in its RTL.
set why "Bring-up status that no logic reads"
cov_waive_no_reader toggle {MainbandRxAligner(View)?} \
  {"(dut\.(io_)?locked(_0)?|locked)"} $why mainband_rx_domain
cov_waive_no_reader statement MainbandRxAligner {\slocked <= .*\| locked;} \
  $why mainband_rx_domain
# Words start on the grid of 8 UI, which is assumed here and proven by
# pattern_reader
set why "The words start on the grid of 8 UI, assume_rx_test_first_word_is_whole_groups, proven\
  as assert_rx_test_first_word_is_whole_groups"
cov_waive Unreachable toggle {MainbandRxAligner(View)?} \
  {"(dut\.)?(test_first_ui|io_test_firstWordUi(_0)?|firstUi)\[[012]\]"} $why
cov_waive Unreachable toggle MainbandRxAligner \
  {"dut\.firstFits_(2[5-9]|3[01])"} $why
# Arms of the select by the UI offset, for offsets 25 to 31
cov_waive Unreachable branch MainbandRxAligner \
  {^ternary true dut\.firstFits_(2[5-9]|3[01])\M} $why
