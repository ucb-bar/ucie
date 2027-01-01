# Rules depend on the relation between the registers and the reference
# stream. An XOR of hundreds of bits is hard for a solver unless both sides have
# the same structure, so the bytes that wait for the next beat, with the CRC,
# are proven separately.
source $verif_root/formal/flow/in_steps.tcl
set_proofgrid_per_engine_max_jobs 1
prove -property [join {
      .*assert_flit_68b_tx_inv_registers_match_reference
      .*assert_flit_68b_tx_inv_crc_bytes_at_expected_position} |] \
  -regexp \
  -engine_mode {Hp}
prove -property {.*assert_flit_68b_tx_inv_empty_bytes_are_zero} \
  -regexp -with_proven -engine_mode {Hp}
prove -property {.*assert_flit_68b_tx_inv_unfinished_bytes_match} \
  -regexp -with_proven -engine_mode {Hp}
in_steps [get_property_list -include {type assert} \
  -exclude {name *assert_flit_68b_tx_shut_in_time}] 3
prove -property [get_property_list -include {type {assert cover}} \
  -exclude {name *assert_flit_68b_tx_shut_in_time}] \
  -with_proven -engine_mode {Hp Ht B} -time_limit 120m
prove -property {.*assert_flit_68b_tx_shut_in_time} -regexp -with_proven \
  -engine_mode {N} -time_limit 120m
