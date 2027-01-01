# Proves helpers that depend on each other. Each one is proven to hold one cycle
# after all of them held, which is its step, and then a join turns the steps
# into full proofs. The caller sets asserts to all properties that may be
# helpers.

source $verif_root/formal/sideband/few_at_once.tcl
if {![info exists join_limit]} { set join_limit 5m }
# Each thread runs two engines
set threads [expr {[info exists env(JG_JOBS)] ? max(1, $env(JG_JOBS) / 2) : 2}]
# Jobs per engine for the join, which runs as a single thread
set join_jobs [expr {max(1, $threads / 2)}]
# Step that is already proven often keeps its engines busy until the time is
# up, so the turns are short at first and longer for the remaining steps
set turns {3 10 40 160 480}

# Returns the properties of a list whose names match the pattern. A pattern that
# matches none is a mistake in the script and ends the run, as it would
# otherwise silently leave something out.
proc named {properties pattern} {
  set picked [lsearch -all -inline -regexp $properties $pattern]
  if {[llength $picked] == 0} { error "nothing is named $pattern" }
  return $picked
}

proc still_open {properties} {
  set open {}
  foreach p $properties {
    if {[get_status $p] ne "proven"} { lappend open $p }
  }
  return $open
}
proc proven_of {properties} {
  set proven {}
  foreach p $properties {
    if {[get_status $p] eq "proven"} { lappend proven $p }
  }
  return $proven
}
# Returns the open properties that have no step yet, where a step shows that the
# property holds if all the others hold. The tool has no answer for a property
# that is no longer a helper.
proc weak {properties} {
  set open {}
  foreach p [still_open $properties] {
    set steps infinite
    catch { set steps [get_property_info $p -list sst_max_length] }
    if {$steps eq "infinite" &&
        [get_property_info $p -list max_length] eq "infinite"} {
      lappend open $p
    }
  }
  return $open
}
# Every helper that is set is assumed in the first cycle. With -with_helpers
# each thread would also try to prove all of them, so a thread only gets the few
# that it has to prove, and those take turns. Fully proven helpers are in the
# list too and hold in every cycle, which makes a step much quicker.
proc deal {properties proven threads each} {
  set turn 0
  foreach p $properties {
    lappend dealt([expr {$turn % $threads}]) $p
    incr turn
  }
  foreach thread [array names dealt] {
    set limit [expr {60 + $each * [llength $dealt($thread)]}]s
    prove_back 2 -sst 2 -property [concat $dealt($thread) $proven] \
      -with_proven -time_limit $limit -per_property_time_limit ${each}s \
      -engine_mode {N B}
  }
  wait_back
}
proc only_helpers {properties} {
  global asserts
  foreach p $asserts { catch { assert -clear_helper $p } }
  foreach p $properties { assert -set_helper $p }
}
# Returns the helpers of a group that all pass their step, each depending on the
# others and on what is proven. A helper that fails its step is dropped, and
# then those that held only with it, so that a weak helper does not cost the
# others their proofs.
proc steps_of {name group before turns} {
  global threads
  set kept $group
  only_helpers [concat $kept $before]
  # Trace may be left over from an attempt with fewer helpers
  foreach p $kept { set old($p) [get_property_info $p -list num_traces] }
  while {[llength [weak $kept]]} {
    set failed {}
    foreach each $turns {
      deal [weak $kept] [proven_of $before] $threads $each
      foreach p [weak $kept] {
        if {[get_property_info $p -list num_traces] > $old($p)} {
          lappend failed $p
        }
      }
      if {[llength $failed]} break
    }
    # Those without a trace got no result in time
    set why [expr {[llength $failed] ? "fails its step" : "had no answer"}]
    if {![llength $failed]} { set failed [weak $kept] }
    foreach p $failed {
      puts "DROPPED $name $p $why"
      assert -clear_helper $p
      set kept [lsearch -all -inline -not -exact $kept $p]
    }
  }
  return $kept
}
# Joins the steps into full proofs. A proof run ends as soon as one engine is
# done, and then the properties that another engine had not marked yet stay
# open. So it runs again for those.
proc join_steps {name kept} {
  global join_limit join_jobs
  set_proofgrid_per_engine_max_jobs $join_jobs
  for {set round 0} {$round < 4 && [llength [still_open $kept]]} {incr round} {
    prove -sst 2 -property [still_open $kept] -time_limit $join_limit \
      -with_helpers -with_proven
    puts "HELPERS $name [llength [still_open $kept]] left after join $round"
  }
  set_proofgrid_per_engine_max_jobs 1
}
