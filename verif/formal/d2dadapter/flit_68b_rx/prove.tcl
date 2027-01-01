# The two answers of the CRC check are free here. flit_68b_crc proves that they
# are right for any beats and slots, and a rule of this target proves that the
# check receives the right ones.
stopat dut.check.io_wrong
stopat dut.check.io_firstWrong
prove -property {.*assert_flit_68b_rx_inv_registers_match_reference} \
  -regexp -engine_mode {Hp}
prove -all -with_proven -engine_mode {Hp Ht B} -time_limit 120m
