# Rules depend on the relation between the registers and the reference
# model, and then on the rows of the buffer that the model selects. The model
# and most rules depend on each other. The data in the rows is much harder and
# is proven after them.
source $verif_root/formal/flow/in_steps.tcl
set_proofgrid_per_engine_max_jobs 1
set data {*assert_retry_tx_inv_tracked_bit_in_buffer*
          *assert_retry_tx_inv_tracked_row_parity_even*
          *assert_retry_tx_replay_data*
          *assert_flit_tx_replay_row_stable_until_accepted* *assert_retry_tx_no_buffer_error*
          *assert_retry_tx_inv_read_slice_matches_tracked_row* \
            *assert_retry_tx_inv_read_slice_stable_while_waiting*}
in_steps [get_property_list -include {type assert} \
  -exclude [list name $data]] 3
# Proven rules fix which row is read, so the rows can be compared in slices
prove -property [join {
      .*assert_retry_tx_inv_read_slice_matches_tracked_row(:.*)?
      .*assert_retry_tx_inv_read_slice_stable_while_waiting(:.*)?} |] \
  -regexp -with_proven \
  -engine_mode {N Hp}
prove -property {.*assert_retry_tx_inv_tracked_bit_in_buffer} -regexp -with_proven \
  -engine_mode {Hp Ht}
prove -property {.*assert_retry_tx_inv_tracked_row_parity_even} -regexp -with_proven \
  -engine_mode {Hp Ht}
prove -property [get_property_list -include {type assert}] -with_proven \
  -engine_mode {N Hp Ht} -time_limit 120m
prove -property [get_property_list -include {type cover}] -with_proven \
  -engine_mode {Hp Ht} -time_limit 5m
# Most covers need a whole handshake first, and a full buffer or three Naks take
# far longer
source $verif_root/formal/flow/reach.tcl
set runs [list {rst || open && may_start && rdi_trdy && !sink} \
  {rst || fdi_irdy && fdi_valid && fdi_data == 0} \
  {rst || settings_flitTime == 8'd4 && settings_ignoreTime == 12'd8} \
  {rst || record_bits_inStep && record_bits_epoch == epoch}]
reach far {*} $runs 40m
reach full {*cover_retry_tx_full*} [concat $runs {{rst || !record_bits_isNak}}] 60m
reach naks {*cover_retry_tx_nak_sent_three_times* *cover_retry_tx_handshake_done*} $runs 60m
