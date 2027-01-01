# Safety rules and covers come first. The rule that each serial packet ends
# then uses the proven ones as helpers.
set all [get_property_list -include {type {assert cover}}]
set word_end_rule [lsearch -all -inline -regexp $all \
  {assert_link_node_pending_packet_ends$}]
set liveness_rules [lsearch -all -inline -regexp $all \
  {assert_link_node_(idle_after_last_packet|phy_sent_pulse_for_each_word)$}]
if {[llength $word_end_rule] != 1 || [llength $liveness_rules] != 2} {
  error "a rule of the link node is missing"
}
set safety_properties {}
foreach p $all {
  if {$p ni $word_end_rule && $p ni $liveness_rules} {
    lappend safety_properties $p
  }
}
prove -property $safety_properties -time_limit 30m
prove -property $word_end_rule -with_proven -time_limit 30m

# Report for each word follows from these rules alone, so the design is cut
# away in this task
set proven_facts $word_end_rule
foreach fact_name {pending_count_no_overflow idle_after_min_low_time
                   phy_sent_pulse_after_last_bit
                   phy_word_count_matches_pending} {
  lappend proven_facts {*}[lsearch -all -inline -regexp $all \
    "assert_link_node_$fact_name\$"]
}
foreach p $proven_facts {
  if {[get_status $p] ne "proven"} { set liveness_rules {} }
}
if {[llength $proven_facts] != 5} { error "a helper of the link node is missing" }
if {[llength $liveness_rules]} {
  task -create left -source_task <embedded> -copy_assumes -copy_stopats \
    -copy [concat $proven_facts $liveness_rules]
  stopat -task left {io_txIn_ready io_txOut_fwClockD0 io_ctrl_phyTxLeft
    io_ctrl_txIdle}
  task -set left
  foreach p $proven_facts { assume -from_assert [regsub {^[^:]*::} $p left::] }
  foreach p $liveness_rules {
    prove -property [regsub {^[^:]*::} $p left::] -time_limit 15m
    set result_task($p) left
  }
  task -set <embedded>
}
