# Rules depend on the helpers for the registers and for the position in the
# flit. An XOR of hundreds of bits is hard for a solver unless both sides have
# the same structure, so one of the helpers is for the CRC that waits for the
# next beat.
source $verif_root/formal/flow/in_steps.tcl
set_proofgrid_per_engine_max_jobs 1
prove -property {.*assert_flit_rx_inv_beat_position_matches_reference} \
  -regexp -engine_mode {Hp}
prove -property [join {
      .*assert_flit_rx_inv_first_crc_held(:.*)?
      .*assert_flit_rx_inv_first_crc_partial_matches(:.*)?} |] \
  -regexp -with_proven \
  -engine_mode {Hp}
in_steps [get_property_list -include {name *assert_*_inv_* type assert}] 2
in_steps [get_property_list -include {type assert}] 3
prove -all -with_proven -engine_mode {Hp Ht B}
