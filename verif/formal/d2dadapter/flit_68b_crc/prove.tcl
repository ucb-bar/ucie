# XOR of hundreds of bits is hard for a solver unless both sides have the
# same structure, so the register that waits for the next beat is proven first
prove -property [join {
      .*u_spec.*
      .*assert_crc_model_inv_partial_sum_matches(:.*)?
      .*assert_crc_model_inv_step_count_in_range(:.*)?
      .*assert_flit_68b_crc_inv_previous_crc_part_matches(:.*)?
      .*assert_flit_68b_crc_inv_split_crc_matches_whole(:.*)?
      .*assert_flit_68b_crc_inv_start_crc_part_matches(:.*)?} |] \
  -regexp -engine_mode {Hp N}
prove -all -with_proven -engine_mode {Hp N B}
