# The stream and group checks need each lane's register tied to the spec's, as
# lemmas. Those bits are inductive only together, and the engines find that one
# lane at a time, so prove them first, lane by lane.
set all [get_property_list -include {type assert}]
for {set l 0} {$l < 16} {incr l} {
  set lane {}
  foreach p $all {
    if {[string first "g_lane\[$l\].g_state" $p] >= 0} { lappend lane $p }
  }
  prove -property $lane -with_proven
}
prove -all -with_proven
