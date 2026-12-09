# The main properties prove on their own, and the lemmas only slow them down, so
# prove those first without them. The bound on the wait needs the lemmas, and
# each lemma needs the ones before it, so prove the lemmas one at a time in
# order and the bound last. Each has a time limit, so one that never converges
# fails cleanly.
set c {.*u_checker\.}
set lem "${c}(assert|cover)_pc_lem_"
set base {}
# Every vacuity check goes in the first pass, the lemmas' own included, as
# each is a quick cover that needs no lemma.
foreach p [get_property_list -include {type {assert cover}}] {
  if {![string match {*:precondition*} $p] &&
      [regexp "${lem}|${c}assert_pc_verdict_live\$" $p]} continue
  lappend base $p
}
prove -property $base -time_limit 40m
foreach l {rx_quiet dev_done fin_sync flips unstuck srv_sync srv_prev
           started post cnt_t quiet_t wait_first wait_pre post_t wait_post} {
  prove -property "${c}assert_pc_lem_${l}\$" -regexp -with_proven \
    -time_limit 10m
}
prove -property "${c}(assert_pc_verdict_live|cover_pc_lem_.*)\$" -regexp \
  -with_proven -time_limit 20m
