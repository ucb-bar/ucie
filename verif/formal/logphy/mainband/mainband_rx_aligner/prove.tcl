# Default engines take far longer than these to find the proofs
proc prove_part {pattern each total} {
  set rules [get_property_list -include "name $pattern type assert"]
  if {![llength $rules]} { return }
  prove -property $rules -with_proven -engine_mode {Hp N Ht Tri B} \
    -per_property_time_limit $each -time_limit $total
}
# Facts that the rules for Active and the plain tests hold between two words
# are proven first and as one, and everything else follows from them within a
# word. They don't depend on the bursts, and prove far faster without the facts
# about bursts.
prove_part *_h_inv 10m 10m
foreach part {train judged marks waits place first kept moved left} {
  prove_part *u_fv.assert_mainband_rx_aligner_h_$part 10m 10m
}
prove_part *u_fv.*assert_mainband_rx_aligner* 10m 40m
# Positions where a burst may start are proven first, one start at a time.
# Each part of the aligner's state is then proven one step ahead from all of
# them, and then all parts together from reset. The output words follow from the
# state, and the rules of the bursts from these words.
foreach part {g_late* g_place* g_next* assert_aligner_bursts_inv_*_else \
    g_step* assert_aligner_bursts_inv_all_facts \
    assert_aligner_bursts_inv_kept assert_aligner_bursts_inv_from \
    assert_aligner_bursts_inv_shift assert_aligner_bursts_inv_at_once \
    *assert_aligner_bursts_inv_first *assert_aligner_bursts_inv_shifted \
    *assert_aligner_bursts_inv_word*} {
  prove_part *u_bursts_inv.$part 10m 90m
}
# Checker of the first start allows any Valid, and its state proves without
# further helpers
prove_part *u_first_inv.assert* 10m 10m
prove_part *u_first.*assert* 10m 20m
prove_part *u_bursts.assert* 10m 40m
prove -property [get_property_list -include {type {assert cover}}] \
  -with_proven -per_property_time_limit 10m -time_limit 1h
