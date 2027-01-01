# Proves asserts that depend on each other. Each round checks all of them
# together over a number of steps, from any state that meets them, and leaves
# out those that fail in the next round. A bounded run from reset covers the
# first steps, and the tool then reports the rest as proven. This takes minutes,
# where a separate proof from reset can take hours for each. Asserts that fail
# remain open for the proofs that follow.
proc in_steps {asserts steps} {
  set asserts [lmap p $asserts {
    if {[get_status $p] eq "proven"} { continue }
    set p
  }]
  if {![llength $asserts]} { return }
  foreach p $asserts { assert -set_helper $p }
  while {[llength $asserts]} {
    set r [prove -property $asserts -with_proven -sst $steps \
      -max_trace_length [expr {$steps + 1}] -engine_mode {Hp Ht} \
      -time_limit 60m]
    set breaks {}
    foreach t [dict get $r sst_traces] {
      lappend breaks {*}[dict get $t properties]
    }
    set left {}
    foreach p $asserts {
      if {[regsub {^.*::} $p {}] in $breaks} {
        assert -clear_helper $p
        puts "STEPS $steps, $p breaks"
      } else {
        lappend left $p
      }
    }
    if {[llength $left] == [llength $asserts]} { break }
    set asserts $left
  }
  puts "STEPS $steps, [llength $asserts] asserts hold"
  if {![llength $asserts]} { return }
  prove -property $asserts -with_proven -engine_mode {Ht} \
    -max_trace_length [expr {$steps + 4}] -time_limit 60m
  prove -property $asserts -with_proven -sst $steps -engine_mode {Hp} \
    -time_limit 60m
  foreach p $asserts { assert -clear_helper $p }
}
