# Rules depend on the helpers for the registers and for the position in the
# flit. An XOR of hundreds of bits is hard for a solver unless both sides have
# the same structure, so one of the helpers is for the CRC that waits for the
# next beat.
source $verif_root/formal/flow/in_steps.tcl
set_proofgrid_per_engine_max_jobs 1
prove -property {.*assert_flit_tx_inv_registers_match_reference} \
  -regexp -engine_mode {Hp}
prove -property [join {
      .*assert_flit_tx_inv_first_crc_held(:.*)?
      .*assert_flit_tx_inv_first_crc_partial_matches(:.*)?} |] \
  -regexp -with_proven \
  -engine_mode {Hp}
in_steps [get_property_list -include {type assert} \
  -exclude {name *assert_flit_tx_shut_in_time}] 3
prove -property [get_property_list -include {type {assert cover}} \
  -exclude {name *assert_flit_tx_shut_in_time}] \
  -with_proven -engine_mode {Hp Ht B} -time_limit 120m
# Gate shuts eventually
prove -property {.*assert_flit_tx_shut_in_time} -regexp -with_proven \
  -engine_mode {N} -time_limit 120m
