# Rules on the messages need facts about the inside, which are proven first
# and in steps. Each step has its own task and uses only facts that an earlier
# step has proven in this run, so a fact that stays open is never used.
if {[info commands is_strict] eq ""} {
  source [file join [file dirname [info script]] strict.tcl]
}
set all_rules {}
foreach p [get_property_list -task <embedded> -include {type assert}] {
  if {![string match *:precondition* $p]} { lappend all_rules $p }
}
# Rules that a target has already proven separately keep their result
foreach p [array names result_task] {
  set there [regsub {^[^:]*::} $p "$result_task($p)::"]
  if {[get_status $there] eq "proven"} { set proven($p) $result_task($p) }
}
# Name that matches nothing would silently leave out a fact. Each alternative
# of a pattern therefore has to match something, or the run ends with an error.
# `parts_of` returns the pattern once for each alternative, in every group.
proc parts_of {pattern} {
  set pattern "(?:$pattern)"
  set parts [list $pattern]
  set groups {}
  for {set at 0} {$at < [string length $pattern]} {incr at} {
    switch -- [string index $pattern $at] {
      \\ { incr at }
      \[ { set at [string first \] $pattern $at+2] }
      ( { lappend groups [list $at] }
      | { lset groups end end+1 $at }
      ) {
        set bars [lassign [lindex $groups end] from]
        set groups [lrange $groups 0 end-1]
        set before [string range $pattern 0 $from-1]
        set after [string range $pattern $at+1 end]
        regexp {^\((\?[:!=])?} [string range $pattern $from $at] opening
        # Negative lookahead lists what may not follow, so it isn't a name to
        # look for
        if {[string match *!* $opening] || ![llength $bars]} { continue }
        set start [expr {$from + [string length $opening]}]
        foreach bar [concat $bars $at] {
          set part [string range $pattern $start $bar-1]
          lappend parts "${before}(?:$part)$after"
          set start [expr {$bar + 1}]
        }
      }
    }
  }
  return $parts
}
array unset looked_for
proc look_for {names there} {
  global looked_for
  foreach name $names {
    if {[info exists looked_for($name)]} { continue }
    set looked_for($name) 1
    foreach part [parts_of $name] {
      if {[lsearch -regexp $there $part] < 0} {
        error "nothing is named $part, from the pattern $name"
      }
    }
  }
}
proc rules_named {names} {
  global all_rules
  look_for $names $all_rules
  set found {}
  foreach p $all_rules {
    foreach n $names {
      if {[regexp $n $p]} { lappend found $p; break }
    }
  }
  return $found
}
# Rules that only hold with a strict form are listed here, and their step
# has "strict" in its name. Rules that something happens eventually also use the
# limit to one packet with an unknown opcode, as a remote that sends one after
# the other keeps the Link down forever.
set needs_strict {
  {::assert_inv_mark_(up_never|error_down)$}
    assume_rdi_phy_active_only_when_requested
  {::exchange_through_retrain_link_(that_ends_not_up|up_not_ending)$}
    assume_rdi_phy_active_only_when_requested
}
proc strict_for {p} {
  global needs_strict
  set names {}
  if {[get_property_info $p -list liveness]} \
      { lappend names assume_remote_messages_one_odd_kind_only }
  foreach {rule forms} $needs_strict {
    if {[regexp $rule $p]} { lappend names {*}$forms }
  }
  return $names
}
proc assumes_with {names} {
  set taken {}
  foreach p [get_property_list -task <embedded> -include {type assume}] {
    if {![is_strict $p] || [regsub {.*[.:]} $p {}] in $names} {
      lappend taken $p
    }
  }
  return $taken
}
# Copy of a strict form is also off until its task enables it
proc take_strict {task} {
  set forms {}
  foreach p [get_property_list -task $task -include {type assume}] {
    if {[is_strict $p]} { lappend forms $p }
  }
  if {![llength $forms]} { return }
  if {![string match *strict* $task]} {
    error "$task takes $forms, and its name doesn't say so"
  }
  assume -enable $forms
  puts "STEP $task takes $forms"
}
# Arguments of a step, in this order:
# - name and time limit
# - rules to prove and facts to use
# - nets to leave undriven
# - from any state, which leaves out the reset values and so proves more
#
# Proof with free clocks takes several times as long as with one clock.
proc time_for {time} {
  global CLOCKS
  if {[llength $CLOCKS] == 1} { return $time }
  if {![regexp {^(\d+)m$} $time -> minutes]} { error "time $time" }
  return [expr {max($minutes, min(6 * $minutes, 180))}]m
}
# With three clocks most of the Adapter still runs on clk alone, so a rule on
# clk is tried first with a clk that moves in every step of the tool. This loses
# nothing. Between two rising edges of clk only a reset and flops on the other
# clocks can change. A reset always lasts over an edge of clk, as
# `assume_adapter_clocks_clk_in_reset` requires, and the other flops are left
# undriven here. Each run with free clocks therefore has a run here with the
# same values at every edge of clk, made of the first and the last step of each
# period.
#
# Only assumptions and facts with the same meaning in both runs are used. These
# are the ones at the edges of clk, and the ones that hold in every single step
# without a look at another one. Those on another clock, those on how the clocks
# move from step to step, and the synchronizer models are left out.
#
# Inputs of clk change only with its edge, so they are also held here from
# one edge to the next. Otherwise the flops would take values that no assumption
# at the edges has checked. The inputs of the other clocks stay free, and so do
# the two clock requests, which are asynchronous by the spec.
#
# Reverse doesn't hold, so a counterexample from here means nothing and its
# rule is tried again with free clocks. A rule that only stays open isn't tried
# again, as that is even harder, except in the last two steps.
array unset clock_from
set open_flops {}
# Clock that drives a net, which has to be connected by plain wires. A gate,
# an inverter or a divider in between is an error.
proc clock_of {net} {
  global CLOCKS clock_from
  # Two clocks arrive as a list inside a list, and count as no clock
  set net [join [join $net]]
  if {[llength $net] != 1} { return {} }
  if {![info exists clock_from($net)]} {
    set at $net
    while {$at ni $CLOCKS} {
      set next [join [get_fanin -show_expr $at]]
      if {![regexp {^[\w.]+(\[\d+\][\w.]*)*$} $next] || $next eq $at} {
        error "the clock $net comes from $next"
      }
      set at $next
    }
    set clock_from($net) $at
  }
  return $clock_from($net)
}
proc is_on_clk {p} {
  if {![regexp {rising} [get_property_info $p -list edge]]} { return 0 }
  return [expr {[clock_of [get_property_info $p -list clock]] eq "clk"}]
}
# Fact in an `always_comb` looks at one step only. It is proven for every step
# with free clocks, so it also holds in the steps of a run on clk alone. As a
# rule it is proven there only if it stays the same between these steps, which
# `stays_between` checks.
#
# Fact without a clock that looks at another step, or that reads a clock as a
# value, would mean something else there and ends the run with an error. The
# tool returns the text of a fact from Tcl. The text of a fact from a file is
# read from the file.
array unset without_clock
set looks_further {##|\|=>|\$(past|stable|changed|rose|fell|sampled)\M|}
append looks_further {\$(global_clock|\w+_gclk)\M|\m(s_\w+|nexttime|eventually|}
append looks_further {always|until\w*|throughout|within|intersect)\M}
proc has_no_clock {p} {
  global CLOCKS without_clock looks_further
  if {[info exists without_clock($p)]} { return $without_clock($p) }
  set without_clock($p) 0
  foreach part {clock edge} {
    if {[join [get_property_info $p -list $part]] ne ""} { return 0 }
  }
  set text [join [get_property_info $p -list expression]]
  set place [join [get_property_info $p -list file]]
  if {[llength $place]} {
    set fh [open [lindex $place 0]]
    set lines [lrange [split [read $fh] \n] [lindex $place 1]-1 end]
    close $fh
    set text {}
    foreach line $lines {
      append text [regsub {//.*$} $line {}] \n
      if {[string first ";" $line] >= 0} { break }
    }
    if {![regexp {\massert\M} $text]} { error "$p isn't at its line" }
  }
  if {[regexp $looks_further $text found]} {
    error "$p has no clock and looks at other steps with $found"
  }
  foreach net [get_fanin -transitive $p -avoid_pin flop_clock -silent] {
    if {$net in $CLOCKS} { error "$p has no clock and reads $net" }
  }
  return [set without_clock($p) 1]
}
# Flops of the checkers on clk whose reset comes from another clock domain. They
# are left undriven too. Any other flop of this kind is an error.
set reset_elsewhere {^u_fv\.(u_fdi_\w+\.g_seen_late\.\w+\.u_back\.edges_left|}
append reset_elsewhere {u_fdi_stall\.stalled_q|}
append reset_elsewhere \
  {u_fdi_stall\.u_(outside|not_stalled)\.u_back(_again)?\.edges_left)$}
if {[llength $CLOCKS] > 1} {
  if {[llength [get_design_info -list latch -silent]]} { error "a latch" }
  array unset flop_files
  array unset flop_names
  foreach flop [get_design_info -list flop -silent] {
    regsub {(\[\d+\])+$} $flop {} array_name
    set flop_names($array_name) 1
    lassign [lindex [get_flop_info $flop -silent] 0] name clock data reset \
      value type place
    set flop_files([lindex $place 0]) 1
    set from [clock_of [list $clock]]
    if {$from eq ""} { error "$flop has no clock of its own" }
    if {$from ne "clk"} { lappend open_flops $flop; continue }
    if {$type ne "async"} { continue }
    foreach net $reset {
      foreach source [get_fanin -transitive $net \
          -filter_out non_boundary -silent] {
        if {$source in {rst chip_rst clk}} { continue }
        if {![regexp $reset_elsewhere $flop]} {
          error "the reset of $flop comes from $source"
        }
        if {$flop ni $open_flops} { lappend open_flops $flop }
      }
    }
  }
  # Tool treats the words of a memory as flops, and each one is checked
  # above
  foreach memory [get_design_info -list array -silent] {
    if {![info exists flop_names($memory)]} { error "$memory has no flops" }
  }
  foreach file [array names flop_files] {
    set fh [open $file]
    if {[regexp {\mnegedge\M} [read $fh]]} { error "a falling edge in $file" }
    close $fh
  }
  puts "STEP on_clk leaves [llength $open_flops] flops open"
}
# Rule without a clock also has to hold in the steps between two edges of clk.
# It does if it holds in the first and the last of them and everything that it
# reads through plain logic stays the same in between. This is true for flops on
# clk that aren't left undriven, for a reset, which leaves the reset values
# behind, and for the inputs that `assume_adapter_clocks_control_in` holds
# between two edges. It isn't true for any other input, an undriven net, a clock
# or an undriven flop.
if {[llength $CLOCKS] > 1} {
  array unset held_nets
  foreach net [get_fanin u_clocks.control_in] {
    set held_nets([regsub {(\[[\d:]+\])+$} $net {}]) 1
  }
  set inputs_on_clk {}
  foreach input [lsort [array names held_nets]] {
    if {$input ni {fdi_lpWakeReq rdi_plClkReq}} { lappend inputs_on_clk $input }
  }
  puts "STEP on_clk holds [llength $inputs_on_clk] inputs between two edges"
  array unset open_names
  foreach flop $open_flops {
    set open_names([regsub {(\[\d+\])+$} $flop {}]) 1
  }
}
# Net without a driver is free, unless it is tied to a constant. The tool
# shows the constant for a tied net, and the net itself for an undriven one.
proc is_constant {net} {
  if {$net in [get_design_info -list undriven -silent]} { return 0 }
  return [regexp {^\d+'[bdh][\da-fA-F]+$} [join [get_fanin -show_expr $net]]]
}
array unset same_between
proc stays_between {p} {
  global same_between held_nets flop_names open_names CLOCKS
  if {[info exists same_between($p)]} { return $same_between($p) }
  set same_between($p) 0
  if {![has_no_clock $p]} { return 0 }
  set nets_left [get_fanin $p]
  while {[llength $nets_left]} {
    set drivers_next {}
    foreach net $nets_left {
      set plain_net [regsub {(\[[\d:]+\])+$} $net {}]
      if {[info exists nets_seen($plain_net)]} { continue }
      set nets_seen($plain_net) 1
      if {[info exists open_names($plain_net)]} { return 0 }
      if {$plain_net in $CLOCKS} { return 0 }
      if {[info exists flop_names($plain_net)]} { continue }
      if {[info exists held_nets($plain_net)]} { continue }
      if {$plain_net in {rst chip_rst}} { continue }
      set drivers [get_fanin $net]
      if {![llength $drivers]} {
        if {[is_constant $net]} { continue }
        return 0
      }
      lappend drivers_next {*}$drivers
    }
    set nets_left $drivers_next
  }
  return [set same_between($p) 1]
}
# Contradicting assumptions would prove anything. One task of each kind
# therefore has to reach a packet some clocks after a reset, with everything
# that it assumes. The results of a task that doesn't are ignored, and the run
# ends with an error.
array unset alive
proc show_alive {task kind} {
  global alive
  set kind "[lindex $kind 0] [expr {[lindex $kind 1] > 0}] [lindex $kind 2]"
  if {[info exists alive($kind)]} { return [expr {$alive($kind) ne "dead"}] }
  cover -name ${task}::cover_alive {@(posedge clk)
    $past(u_fv.rst_checks) && !u_fv.rst_checks ##[8:$] u_fv.rx_done}
  prove -property ${task}::cover_alive -time_limit 20m
  set status [get_status ${task}::cover_alive]
  puts "STEP $task has cover_alive $status"
  set alive($kind) [expr {$status eq "covered" ? $task : "dead"}]
  return [expr {$status eq "covered"}]
}
# Each engine works on one rule at a time by default, with any number of jobs
set at_once [expr {max(1, [get_proofgrid_max_jobs] / 4)}]
set_proofgrid_per_engine_max_jobs $at_once
set_proofgrid_per_engine_max_local_jobs $at_once
# Jasper stops at a task whose name is already used, and everything after it
# would be missing from the run
set renamed {}
proc free_name {name} {
  global renamed
  set free $name
  for {set i 2} {$free in [task -list]} {incr i} { set free ${name}_$i }
  if {$free ne $name} {
    puts "STEP $name is taken, so this one is $free"
    lappend renamed $free
  }
  return $free
}
# Facts that depend on a strict form, directly or through another fact
array unset promised
proc proven_of {rules} {
  global proven
  set found {}
  foreach p $rules { if {[info exists proven($p)]} { lappend found $p } }
  return $found
}
proc pass_promises {task shown facts} {
  global promised
  set leans [string match *strict* $task]
  foreach p $facts { if {[info exists promised($p)]} { set leans 1 } }
  if {$leans} { foreach p $shown { set promised($p) 1 } }
}
# Proves rules on clk alone. Removes the proven ones from the list and returns
# the others.
set at_last 0
# Rule on clk that uses facts of the other clocks is tried with all clocks
# right away
set clk_alone 1
proc prove_on_clk {name time rules facts assumed cuts extra any_state} {
  global CLOCKS open_flops inputs_on_clk result_task proven at_last crossing \
    rdi_arc clk_alone
  set began [tcl_clock seconds]
  set here {}
  if {[llength $CLOCKS] > 1 && $clk_alone} {
    foreach p $rules {
      if {[is_on_clk $p] || [stays_between $p]} { lappend here $p }
    }
  }
  if {![llength $here]} { return $rules }
  set task [free_name ${name}_clk]
  set given {}
  # Facts on the crossings are proven in every step of the tool
  foreach p $facts {
    if {[is_on_clk $p] || [has_no_clock $p] ||
        $p in [rules_named $crossing]} { lappend given $p }
  }
  foreach p [rules_named $rdi_arc] {
    if {[info exists proven($p)] && $p ni $given} { lappend given $p }
  }
  set count 0
  foreach p $given { incr count [has_no_clock $p] }
  puts "STEP $task takes $count facts without a clock"
  set taken {}
  # Rule without a clock also needs the two clock requests held between edges
  set always_along {assume_adapter_clocks_start_in_reset$}
  foreach p $here {
    if {![is_on_clk $p]} {
      set always_along {assume_adapter_clocks_(control_in|start_in_reset)$}
    }
  }
  foreach p $assumed {
    if {[regexp $always_along $p] || [is_on_clk $p]} {
      lappend taken $p
    }
  }
  task -create $task -source_task <embedded> -copy_stopats \
    -copy [concat $here $given $taken]
  take_strict $task
  assume -name ${task}::assume_${task}_moves {##1 clk != $past(clk)}
  assume -name ${task}::assume_${task}_inputs \
    "!\$rose(clk) |-> \$stable({[join $inputs_on_clk {, }]})"
  if {$extra ne ""} { assume -name ${task}::assume_${task}_extra $extra }
  foreach net [concat $open_flops $cuts] { stopat -task $task $net }
  if {$any_state} {
    foreach flop [get_design_info -list flop -silent] {
      if {$flop ni $open_flops} { abstract -init_value -task $task $flop }
    }
  }
  foreach p $given { assume -from_assert [regsub {^[^:]*::} $p ${task}::] }
  if {![show_alive $task [list $any_state [llength $cuts] \
      [expr {$extra ne ""}] [string match *strict* $task]]]} {
    task -set <embedded>
    return $rules
  }
  set goals {}
  foreach p $here { lappend goals [regsub {^[^:]*::} $p ${task}::] }
  regexp {^(\d+)m$} $time -> minutes
  prove_goals $goals [expr {2 * $minutes}]m
  set left {}
  set count 0
  foreach p $rules {
    if {$p ni $here} { lappend left $p; continue }
    set status [get_status [regsub {^[^:]*::} $p ${task}::]]
    if {$status eq "proven"} {
      set proven($p) $task
      set result_task($p) $task
      incr count
    } elseif {$status eq "cex" || $at_last} {
      lappend left $p
    } else {
      set result_task($p) $task
      puts "STEP $task leaves $p $status"
    }
  }
  puts "STEP $task proved $count of [llength $here] in\
    [expr {[tcl_clock seconds] - $began}] s"
  pass_promises $task [proven_of $here] $given
  task -set <embedded>
  return $left
}
proc prove_step {name time wanted given {cuts {}} {any_state 0}} {
  global proven
  task -set <embedded>
  set name [free_name $name]
  set rules {}
  if {![llength [rules_named $wanted]]} { error "$name has nothing to prove" }
  foreach p [rules_named $wanted] {
    if {![info exists proven($p)]} { lappend rules $p }
  }
  # With an empty list the tool would prove every property
  if {![llength $rules]} { puts "STEP $name has nothing left"; return }
  set facts {}
  foreach p [rules_named $given] {
    if {[info exists proven($p)]} { lappend facts $p }
  }
  # Rule that is also assumed would prove itself
  foreach p $rules {
    if {$p in $facts} { error "$name assumes $p, which it is to prove" }
  }
  set plain {}
  set strict {}
  set forms {}
  foreach p $rules {
    set needed [strict_for $p]
    if {[llength $needed]} {
      lappend strict $p
      lappend forms {*}$needed
    } else {
      lappend plain $p
    }
  }
  if {[llength $plain]} {
    prove_rules $name $time $plain $facts [assumes_with {}] $cuts $any_state
  }
  if {[llength $strict]} {
    prove_rules [free_name ${name}_strict] $time $strict $facts \
      [assumes_with $forms] $cuts $any_state
  }
}
# Engines of the next steps, for proofs that the default engines don't
# finish
set engines {}
# Most rules follow from the earlier facts within a few clocks, whatever the
# state is. The tool tries that first, and then a proof from reset.
set near_first 1
proc prove_goals {goals time {engines {}}} {
  global CLOCKS near_first
  set near {}
  foreach p $goals {
    if {![get_property_info $p -list liveness]} { lappend near $p }
  }
  # With free clocks an edge of clk takes at least two steps of the tool
  set steps [expr {[llength $CLOCKS] > 1 ? 10 : 4}]
  if {$near_first && [llength $near]} {
    set seconds [expr {min(600, max(60, 3 * [llength $near]))}]
    prove -property $near -sst $steps -time_limit ${seconds}s
  }
  prove -property $goals -time_limit $time {*}$engines
}
proc prove_rules {name time rules facts assumed cuts any_state} {
  global result_task proven engines
  set began [tcl_clock seconds]
  set rules [prove_on_clk $name $time $rules $facts $assumed $cuts {} \
    $any_state]
  if {![llength $rules]} { return }
  task -create $name -source_task <embedded> -copy_stopats \
    -copy [concat $rules $facts $assumed]
  take_strict $name
  foreach net $cuts { stopat -task $name $net }
  if {$any_state} {
    foreach flop [get_design_info -list flop] {
      abstract -init_value -task $name $flop
    }
  }
  foreach p $facts {
    assume -from_assert [regsub {^[^:]*::} $p ${name}::]
  }
  set here {}
  foreach p $rules { lappend here [regsub {^[^:]*::} $p ${name}::] }
  prove_goals $here [time_for $time] $engines
  set count 0
  foreach p $rules {
    set result_task($p) $name
    if {[get_status [regsub {^[^:]*::} $p ${name}::]] eq "proven"} {
      set proven($p) $name
      incr count
    }
  }
  puts "STEP $name proved $count of [llength $rules] in\
    [expr {[tcl_clock seconds] - $began}] s"
  pass_promises $name [proven_of $rules] $facts
}

# For a rule that follows from a few facts alone. Only the named assumptions are
# used, and the outputs of the block are left undriven. With fewer assumptions a
# proof can only get harder, but the logic to search is much smaller.
proc prove_small {name time wanted given assumed cuts {extra {}}} {
  global result_task proven engines
  set began [tcl_clock seconds]
  task -set <embedded>
  set name [free_name $name]
  set rules {}
  foreach p [rules_named $wanted] {
    if {![info exists proven($p)]} { lappend rules $p }
  }
  if {![llength $rules]} { puts "STEP $name has nothing left"; return }
  set facts {}
  foreach p [rules_named $given] {
    if {![info exists proven($p)]} { puts "STEP $name lacks $p"; continue }
    if {$p in $rules} { error "$name assumes $p, which it is to prove" }
    lappend facts $p
  }
  set taken {}
  set all_assumed [get_property_list -task <embedded> -include {type assume}]
  look_for $assumed $all_assumed
  foreach p $all_assumed {
    # Pattern isn't meant to match a strict form
    if {[is_strict $p] && ![string match *strict* $name]} { continue }
    foreach n $assumed {
      if {[regexp $n $p]} { lappend taken $p; break }
    }
  }
  set rules [prove_on_clk $name $time $rules $facts $taken $cuts $extra 0]
  if {![llength $rules]} { return }
  task -create $name -source_task <embedded> -copy_stopats \
    -copy [concat $rules $facts $taken]
  take_strict $name
  foreach net $cuts { stopat -task $name $net }
  if {$extra ne ""} {
    assume -name ${name}::assume_${name}_extra $extra
  }
  foreach p $facts {
    assume -from_assert [regsub {^[^:]*::} $p ${name}::]
  }
  set here {}
  foreach p $rules { lappend here [regsub {^[^:]*::} $p ${name}::] }
  prove_goals $here [time_for $time] $engines
  set count 0
  foreach p $rules {
    set result_task($p) $name
    if {[get_status [regsub {^[^:]*::} $p ${name}::]] eq "proven"} {
      set proven($p) $name
      incr count
    }
  }
  puts "STEP $name proved $count of [llength $rules] in\
    [expr {[tcl_clock seconds] - $began}] s"
  pass_promises $name [proven_of $rules] $facts
}

# Protocol Layer acknowledges a stall eventually only if its words are
# accepted, and its own proof depends on that. This may therefore be assumed
# only once fst_drains is proven, and fst_drains itself never uses it.
proc prove_answered {name time wanted given assumed cuts} {
  global proven
  foreach p [rules_named {{assert_fdi_stall_offer_drained_eventually$}}] {
    if {![info exists proven($p)]} {
      puts "STEP $name waits for fst_drains"
      return
    }
  }
  prove_small $name $time $wanted $given $assumed $cuts {
    @(posedge clk) disable iff (dom_rst)
      fdi_plStallReq |-> s_eventually fdi_lpStallAck}
}

# For facts that depend on each other in no known order. Each round uses only
# what the earlier rounds have proven, and the last one adds nothing.
proc prove_rounds {name time wanted given} {
  global proven
  for {set round 1} {$round <= 9} {incr round} {
    set before [array size proven]
    set open {}
    foreach p [rules_named $wanted] {
      if {![info exists proven($p)]} { lappend open $p }
    }
    if {![llength $open]} { return }
    prove_step ${name}_$round $time $wanted $given
    if {[array size proven] == $before} { break }
  }
  foreach p $open {
    if {![info exists proven($p)]} { puts "STEP $name leaves $p" }
  }
}

# The same for facts that each depend on the ones before
proc prove_in_turn {name time wanted {given {}}} {
  set number 0
  foreach rule $wanted {
    incr number
    prove_step ${name}_$number $time [list $rule] $given
    lappend given $rule
  }
}

set crossing {}
# Assumptions on the state changes of RDI use all clocks, so a run on clk
# alone wouldn't have them. This is the same rule at the edges of clk.
set rdi_arc {::assert_inv_rdi_arc$}
set rdi_state rdi_plStateSts
set sts_q u_fv.u_rdi_status.rdi_state_q
assert -name assert_inv_rdi_arc "@(posedge clk) disable iff (u_fv.dom_rst)
  $rdi_state == $sts_q || $rdi_state == 4'hA || $rdi_state == 4'hC && $sts_q != 4'hA ||
  $rdi_state == 4'h9 && !($sts_q inside {4'hA, 4'hC}) ||
  $rdi_state == 4'h0 && $sts_q inside {4'h9, 4'hA, 4'hC} ||
  $rdi_state == 4'h1 && $sts_q inside {4'h0, 4'h3, 4'hB} ||
  $rdi_state == 4'h3 && $sts_q == 4'h1 || $rdi_state == 4'hB && $sts_q inside {4'h1, 4'h3}"
lappend all_rules <embedded>::assert_inv_rdi_arc
# Only packets of a known length are in the queues, and only the link manager
# creates messages for the Adapter of the remote
set sources {u_inv\.assert_(?:\w+_)?inv_(\w+_(known|to|pays)|sends_message)$}
set fdi_puts {u_inv_fdi_\d.*assert_(?:\w+_)?inv_put_}
set fdi_queues {u_inv_fdi_\d.*assert_adapter_inside_inv_queue_}
set rdi_puts {u_inv_rdi_\d.*assert_(?:\w+_)?inv_put_}
set rdi_queues {u_inv_rdi_\d.*assert_adapter_inside_inv_(no_|queue_)}
# Both ports count words as the checker does, for any output of the queues
set rdi_node dut.d2dSideband.sidebandChannel.rdiIntfNode
set queue_out [list $rdi_node._txDequeue_io_out_bits \
  $rdi_node._txDequeue_io_out_valid]
set next {u_inv\.assert_adapter_inside_inv_next_known$}
set ports {u_inv\..*inv_(\w*credits|next_length|rx_|tx_|wake_)}
set arrived {u_inv\.assert_(?:\w+_)?inv_arrived_}
set hears {u_inv\..*assert_(?:\w+_)?inv_(left_wh|receives_)}
set flags [list {u_inv\..*assert_(?:\w+_)?inv_(one_awaited|left_sent|received_left)$} \
  {u_inv\..*assert_adapter_inside_inv_(resp_left_sent|resp_sent_requested|sends_message)$}]
# One message of a kind at a time
set moves [list {u_inv_messages\..*assert_(?:\w+_)?inv_(send_kind|flag_\w+)$} \
  {u_inv_messages\.assert_(?:\w+_)?inv_(low_long|none_sent_low|false_link_ends)$} \
  {u_inv_messages\.assert_(?:\w+_)?inv_(sends_up|drop_\w+|next_true)$} \
  {u_inv_messages\.assert_(?:\w+_)?inv_(take|start_known|other_out|out_steady)$}]
set queue {u_inv_messages\.assert_(?:\w+_)?inv_(queue_right|room)$}
set rounds {u_inv\.g_round\[[23]\]}
set response \
    {u_inv\.assert_adapter_inside_inv_(answer_(in_|leaves_)|resp_in_active)}
set base [concat [list $sources $fdi_queues $rdi_queues $next $ports $hears \
  $queue] $flags $moves]

# Content of a queue follows from what is written, for any source and any
# reader
set channel dut.d2dSideband.sidebandChannel
set fdi_queue_ports {}
set rdi_queue_ports {}
set up_queue_ports {}
foreach i {0 1 2 3} {
  foreach port {io_enq_valid io_enq_bits io_deq_ready} {
    lappend fdi_queue_ports \
      $channel.fdiIntfNode.priorityQueue.queues_$i.$port
    lappend rdi_queue_ports $channel.rdiIntfNode.txQueues_$i.$port
    lappend up_queue_ports $channel.fdiIntfNode.txQueues_$i.$port
  }
}
foreach port {io_enq_valid io_enq_bits_packet io_enq_bits_fromFdi
    io_deq_ready} {
  lappend up_queue_ports $channel.layerOutBuffer.$port
}

# Each of these follows from the assumptions alone within minutes, so they are
# proven first and later steps may use them
set plain {d2d_adapter_active_over_rdi_active d2d_adapter_clk_ack_down d2d_adapter_clk_ack_up \
  d2d_adapter_max_speed_settled d2d_adapter_no_irdy_in_reset d2d_adapter_no_valid_in_reset \
  d2d_adapter_protocol_fixed \
  d2d_adapter_stall_clean d2d_adapter_wake_with_request \
  adapter_errors_linkerror_held adapter_errors_shown_real adapter_errors_timeout_code \
  adapter_errors_fatal_shown_after adapter_mainband_data_held adapter_mainband_waits_on_fdi \
  adapter_mainband_offer_is_remote adapter_mainband_error_real adapter_mainband_taken_flushed \
  adapter_mainband_sent_or_dropped adapter_mainband_sent_once \
  adapter_mainband_trdy_before_move adapter_mainband_valid_alone adapter_state_disabled_done \
  adapter_state_disabled_in_linkreset adapter_state_disabled_kept \
    adapter_state_disabled_not_lowered \
  adapter_state_disabled_passed_on adapter_state_inband_low_below adapter_state_inband_stays \
  adapter_state_link_state_shown adapter_state_linkerror_exit_clean \
  adapter_state_linkreset_done adapter_state_linkreset_passed_on adapter_state_rdi_state_shown \
  adapter_state_recenter_done adapter_state_recenter_in_bring_up adapter_state_recenter_no_gap \
  adapter_state_recenter_passed adapter_state_recenter_each_retrain \
    adapter_state_recenter_in_retrain \
  adapter_state_retrain_after_rdi adapter_state_retrain_exit_waits \
  config_port_receiver_clocks config_port_sender_clocks fdi_config_completion_low_in_reset \
  fdi_clock_req_asserted_before_state_exit fdi_clock_req_error_reports_only_with_clocks_on \
    fdi_clock_req_sideband_only_with_clocks_on fdi_link_info_trainerror_held_through_linkerror \
    fdi_link_info_sampled_protocol_is_streaming_raw \
  fdi_link_info_inband_pres_new_for_each_link fdi_link_info_no_phy_power_state \
    fdi_link_info_protocol_valid_falls_only_when_down fdi_link_info_protocol_stable_while_sampled \
  fdi_link_info_format_is_raw fdi_link_info_outputs_low_in_reset \
    fdi_link_info_protocol_is_streaming fdi_receive_data_only_while_open \
    fdi_receive_data_low_in_reset fdi_receive_stream_id \
  fdi_receive_stream_id_in_reset fdi_receive_tied_stream_id_stable \
    fdi_state_linkerror_held_while_requested fdi_state_no_power_state \
  fdi_transfer_trdy_low_in_reset req_ack_ack_rises_after_req req_ack_ack_held_while_req \
    req_ack_ack_low_in_reset req_ack_tied_req_never_drops \
  req_ack_req_held_until_ack mailbox_request_end_requested mailbox_request_end_held \
    mailbox_request_kept_here \
  mailbox_request_one_at_a_time register_access_one_at_a_time rdi_state_req_nop_after_reset \
    rdi_state_req_code_defined \
  rdi_state_req_nop_before_new_req_in_reset rdi_state_req_retrain_only_from_active \
    rdi_state_req_nop_before_active_req_in_retrain \
  rdi_reset_lp_control rdi_reset_lp_sideband rdi_reset_lp_transmit rdi_reset_lp_wake \
    rdi_stall_ack_falls_after_req_falls \
  rdi_stall_ack_low_after_reset rdi_stall_ack_rises_after_req rdi_state_allowed_transitions \
    rdi_state_reset_state_after_reset rdi_state_code_defined word_order_no_unrequested_word \
  word_order_bypassed_word_unchanged}
# With separate clocks these need facts from later steps
set crossed {d2d_adapter_no_irdy_in_reset d2d_adapter_no_valid_in_reset d2d_adapter_stall_clean \
  adapter_mainband_waits_on_fdi adapter_mainband_offer_is_remote adapter_mainband_error_real \
    adapter_mainband_taken_flushed \
  adapter_mainband_sent_or_dropped adapter_mainband_sent_once \
  adapter_mainband_trdy_before_move fdi_receive_data_only_while_open \
    word_order_no_unrequested_word word_order_bypassed_word_unchanged}
set plain_rules {}
foreach n $plain {
  if {[llength $CLOCKS] > 1 && $n in $crossed} { continue }
  lappend plain_rules "\\.assert_$n\$"
}
# With one clock `lp_irdy` on RDI is high for a word and for the query after a
# stall, but never for both at once
if {[llength $CLOCKS] == 1} {
  set mainband dut.d2dMainband
  assert -name assert_inv_asks_shut "@(posedge clk) disable iff (u_fv.dom_rst)
    !($mainband.txAsking && $mainband.txGate.io_out)"
  lappend all_rules <embedded>::assert_inv_asks_shut
  lappend plain_rules {::assert_inv_asks_shut$} \
    {\.assert_adapter_mainband_taken_flushed_error$} \
    {\.assert_adapter_state_linkerror_in_time$}
}
set at_last 1
prove_step rdi_arc 1m [list $rdi_arc] {}
set at_last 0
prove_step plain 10m $plain_rules {}
prove_step replies 5m \
  [list {u_rdi_clock\.g_dut_resp\.assert_req_ack_ack_(released_)?eventually$}] {}
prove_step replies_wake 10m [list \
  {u_fdi_wake\..*g_dut_resp\.assert_req_ack_ack_released_eventually$}] {}
if {[llength $CLOCKS] == 1} {
  prove_step flushed 5m [list {assert_adapter_mainband_flushed_not_sent$}] {}
}
# Wake request on RDI and the clock request on FDI are low after reset
prove_step request_resets 2m \
  [list {u_fv\.assert_d2d_adapter_(clk_req_reset|wake_req_reset)$}] {}

# Facts on the flops of the block, for later steps. A fact without a clock holds
# in every step of the tool.
proc inside_fact {name text {at {}}} {
  global all_rules
  if {$at eq ""} { set text "u_fv.dom_rst || ($text)" }
  assert -name assert_inv_$name "$at $text"
  lappend all_rules <embedded>::assert_inv_$name
}
set on_clk "@(posedge clk) disable iff (u_fv.dom_rst)"
set fsm dut.linkManager.fsm
# Time in LinkError. The count of the block stops one below that of the
# checker.
set error_time u_fv.u_fdi_state.g_linkerror_time.linkerror_cycles
set error_most u_fv.u_fdi_state.MIN_LINKERROR_CYCLES
inside_fact error_time_most "$error_time <= $error_most"
inside_fact error_time_same "$fsm.stateReg != 4'hA || $fsm.linkErrorCount ==
  ($error_time == $error_most ? $error_most - 1 : $error_time)"
inside_fact error_time_outside "$fsm.stateReg == 4'hA || $error_time == 0 ||
  $error_time == $error_most"
inside_fact error_time_starts "$fsm.stateReg == 4'hA || $error_time != 0 ||
  $fsm.linkErrorCount == 0"
inside_fact error_time_runs \
  "($error_time != 0) == (u_fv.u_state.fdi_sts_q == 4'hA)"
inside_fact error_time_over "$fsm.stateReg != 4'hA ||
  !$fsm.linkErrorActiveReqPendingReg || $error_time >= $error_most - 1"
prove_step error_time 5m [list {::assert_inv_error_time_}] {}
prove_step error_least 5m [list {assert_fdi_state_min_linkerror_cycles$}] \
  [list {::assert_inv_error_time_}]
# Exit from LinkError. A request of the Protocol Layer is kept until the
# time has passed, and nothing else inside requests Active.
set both u_fv.u_state.both_in_error
inside_fact error_exit_state "$both |-> $fsm.stateReg == 4'hA" $on_clk
inside_fact error_exit_not_begun "$both && \$past($both) |->
  !dut.linkManager._initSM_io_wantRdiActive" $on_clk
inside_fact error_exit_request "$both && \$past($both) &&
  u_fv.u_state.rdi_req == 4'h1 |-> $fsm.linkErrorActiveReqPendingReg ||
    u_fv.u_state.fdi_req == 4'h1" $on_clk
inside_fact error_exit_quiet "$fsm.stateReg != 4'hA ||
  u_fv.u_state.fdi_sts_q != 4'hA || u_fv.u_state.rdi_sts != 4'h0 ||
  u_fv.u_state.rdi_sts_q != 4'h0 || u_fv.u_state.rdi_req != 4'h1"
inside_fact error_exit_kept "$fsm.linkErrorActiveReqPendingReg |->
  u_fv.u_state.exit_asked" $on_clk
inside_fact error_exit_held "u_fv.u_state.exit_held |=>
  !$fsm.linkErrorActiveReqPendingReg" $on_clk
set exit_begins \
  {::assert_inv_error_exit_(state|not_begun|request|quiet)$}
prove_step error_exit 5m [list $exit_begins] {}
prove_step error_exit_asked 5m [list {::assert_inv_error_exit_(kept|held)$} \
  {u_state\.assert_adapter_state_linkerror_exit_requested$}] [list $exit_begins]
prove_step higher 5m \
  [list {u_state\.assert_adapter_state_(down_exit_cause|higher_in_time|higher_way)$}] \
  [list {::assert_inv_error_exit_} \
    {u_state\.assert_adapter_state_linkerror_exit_(clean|requested)$}]
# FDI shows the speed and width of RDI, and keeps the last ones without a Link
inside_fact speed_kept {{dut.io_fdi_plSpeedmode_r, dut.io_fdi_plLnkCfg_r} ==
  u_fv.last_speed}
inside_fact speed_max_kept "$fsm.stateReg == 4'h0 ||
  fdi_plMaxSpeedmode == dut.io_fdi_plMaxSpeedmode_r"
inside_fact speed_max_live "$fsm.stateReg != 4'h0 ||
  fdi_plMaxSpeedmode == rdi_plMaxSpeedmode"
# LinkError from the Protocol Layer reaches the FDI state from any state, and
# with FDI down its Receiver closes eventually. Neither needs a helper, a
# promise of the local PHY or a credit that RDI returns.
set not_needed {rdi_phy_pass_leaves$|config_port_(last_)?credit_returns$}
set engines {-engine_mode AM}
prove_small always_ends 10m \
  [list {assert_adapter_errors_pulse_reaches_linkerror$} \
    {assert_fdi_receive_closed_eventually_in_down_state$}] {} \
  [list "\\.assume_(?!$not_needed)\\w+\$"] {}
set engines {}
prove_step speed_kept 5m [list {::assert_inv_speed_}] {}
prove_step speed 5m [list {u_fv\.assert_d2d_adapter_(max_speed_shown|speed_shown)$}] \
  [list {::assert_inv_speed_} {assert_d2d_adapter_max_speed_settled$} $rdi_arc]
# With one clock a word passes in the clock in which it is accepted
if {[llength $CLOCKS] == 1} {
  set receive u_fv.u_mainband.u_receive
  set transmit u_fv.u_mainband.u_transmit
  inside_fact word_ahead "$receive.rst || !$receive.tracking ||
    $receive.words_ahead_q < $receive.words_held_q"
  inside_fact word_leaves \
    "$receive.rst || !$receive.out_accepted || $receive.in_accepted"
  inside_fact word_received "$receive.rst || !$receive.out_valid ||
    $receive.out_bits == $receive.in_bits"
  inside_fact word_sent "$transmit.rst || !$transmit.out_valid ||
    $transmit.out_bits == $transmit.in_bits"
  prove_step word_ways 5m [list {::assert_inv_word_}] {}
  prove_step word_order 5m [list {u_mainband\.\w+\.assert_word_order_word_count_no_overflow$} \
    {u_receive\.assert_word_order_words_in_order$}] \
    [list {::assert_inv_word_} {assert_word_order_(bypassed_word_unchanged|no_unrequested_word)$}]
}

# With separate clocks the transmit side has two commands that cross to the
# other clock and back through synchronizers. These facts hold in every step of
# the tool, not only at an edge, as each edge may occur alone.
if {[llength $CLOCKS] > 1} {
  proc crossing_fact {name text {at {}}} {
    global all_rules
    assert -name assert_inv_$name "$at u_fv.dom_rst || $text"
    lappend all_rules <embedded>::assert_inv_$name
  }
  # Coverage run has no models of the synchronizers. The first flop then has
  # no copies of the value that it may have sampled.
  proc stages {flops} {
    global freed
    if {[llength $freed]} { return $flops }
    set there {}
    foreach f $flops {
      if {[regsub {^u_skew_(\w+)\.q$} $f {\1} f] || ![string match *.d? $f]} {
        lappend there $f
      }
    }
    return $there
  }
  set side dut.d2dMainband
  # Command that changed moves on by one flop at a time, and changes again
  # only once it has returned
  foreach g {txGate txAsk txSink} {
    set way {}
    foreach f [stages {u_skew_out_REG.d1 u_skew_out_REG.q u_skew_out_REG.d2
        out_REG_1 out u_skew_settled_REG.d1 u_skew_settled_REG.q
        u_skew_settled_REG.d2 settled_REG_1 settled_REG_2}] {
      lappend way "($side.$g.$f == $side.$g.cmd)"
    }
    set order {}
    for {set i 1} {$i < [llength $way]} {incr i} {
      lappend order "(![lindex $way $i] || [lindex $way [expr {$i - 1}]])"
    }
    crossing_fact round_$g "[join $order { && }] &&
      (!$side.$g.settled || [lindex $way end])"
    set off_$g {}
    foreach f [stages {cmd u_skew_out_REG.d1 u_skew_out_REG.q
        u_skew_out_REG.d2 out_REG_1 out}] {
      lappend off_$g "!$side.$g.$f"
    }
    set off_$g [join [set off_$g] { && }]
  }
  # Both are off when a stall is acknowledged, and stay off until RDI is Active
  set both_off "$off_txGate && $off_txAsk"
  crossing_fact full_stall_off \
    "!(rdi_plStallReq && rdi_lpStallAck) || $both_off"
  crossing_fact none_wanted "u_fv.rdi_active ||
    !$side.txGate.io_desired && !$side.txAsk.io_desired"
  # Query whether RDI continues crosses to the transmit clock, and the
  # answer crosses back. An answer stands for a `pl_trdy` since the stall fell.
  set full u_fv.u_rdi_stall
  crossing_fact since_stall "!($full.stall_acked_seen && u_fv.rdi_active &&
    !rdi_plStallReq && $side.answered_sinceStall) || $full.word_taken_after_stall"
  set back {}
  foreach f [stages {u_skew_settled_REG.d1 u_skew_settled_REG.q
      u_skew_settled_REG.d2 settled_REG_1 settled_REG_2}] {
    lappend back $side.txAsk.$f
  }
  set answer {}
  foreach f [stages {u_skew_answerSeen_REG.d1 u_skew_answerSeen_REG.q
      u_skew_answerSeen_REG.d2 answerSeen_REG_1 answerSeen}] {
    lappend answer $side.$f
  }
  set no_answer "!($side.answered || [join $answer { || }])"
  # Answer from before the stall may still be crossing back. It passes as
  # many flops as the query itself, so none is left once the block counts the
  # new query as received.
  crossing_fact leaves_asked \
    "!u_fv.rdi_leaves || !$side.txAsk.out || !$side.answered"
  for {set i 0} {$i < [llength $back]} {incr i} {
    crossing_fact leaves_back_$i "!u_fv.rdi_leaves || !$side.txAsk.cmd ||
      ![lindex $back $i] || ![lindex $answer $i]"
  }
  crossing_fact leaves_no_answer "!u_fv.rdi_leaves || !$side.txAsk.cmd ||
    !$side.txAsk.settled || $no_answer"
  crossing_fact leaves_unheard \
    "!u_fv.rdi_leaves || !dut.linkManager.io_rdi_tx_answered_0"
  crossing_fact full_known "!u_fv.rdi_active ||
    !(rdi_plStallReq && rdi_lpStallAck) ||
    dut.linkManager.rdiLeaving || dut.linkManager.rdiStalling"
  # Until then the block has registered that RDI may leave
  crossing_fact leaves_known "!u_fv.rdi_leaves ||
    dut.linkManager.rdiLeaving || dut.linkManager.rdiStalling"
  # FDI stays stalled as well. An input is checked at the next edge of its
  # clock, so facts that depend on an input of clk hold at the edges of clk and
  # not between them.
  set stalled dut.fdiStallRequester.io_ctrl_isStalled
  set at_clk "@(posedge clk)"
  crossing_fact halted_acked \
    "!$stalled || fdi_plStallReq && fdi_lpStallAck" $at_clk
  crossing_fact halted_leaving "!u_fv.fdi_active ||
    !dut.linkManager.rdiLeaving || dut.linkManager.rdiStalling ||
    dut.linkManager.linkEnding || $stalled" $at_clk
  crossing_fact halted_full "!u_fv.fdi_active || !u_fv.rdi_active ||
    !(rdi_plStallReq && rdi_lpStallAck) || dut.linkManager.linkEnding ||
    $stalled" $at_clk
  crossing_fact leaves_halted "!u_fv.rdi_leaves || !u_fv.fdi_active ||
    dut.linkManager.linkEnding || fdi_plStallReq && fdi_lpStallAck &&
      $stalled" $at_clk
  crossing_fact leaves_unwanted \
    "!u_fv.rdi_leaves || !$side.txGate.io_desired" $at_clk
  # Gate stays off until RDI continues, and only LinkError can occur with it
  # on
  crossing_fact leaves_off "!u_fv.rdi_leaves || $off_txGate"
  crossing_fact left_off "u_fv.rdi_active || u_fv.rdi_from_error ||
    rdi_plStateSts == 4'hA || $off_txGate" $at_clk
  crossing_fact irdy_from \
    "!rdi_lpIrdy && !rdi_lpValid || $side.txGate.out"
  # Gate stays shut from the stall until RDI is Active again. LinkError
  # comes without a stall. RDI stays there until the gate has followed. Some
  # edges of the transmit clock end its reset and pass on the command, some
  # edges of the control clock return this to the Adapter, and then the same
  # happens again.
  set left "($full.stall_acked_seen && !$full.carried_on)"
  set turns u_clocks
  set tx_reset clkRst_resets.io_out_txDivRst_catcher
  append tx_reset .io_sync_reset_chain.output_chain
  crossing_fact left_shut "!$left || $off_txGate"
  crossing_fact stall_unwanted "!(rdi_plStallReq && rdi_lpStallAck) ||
    !$side.txGate.io_desired" $at_clk
  set edges {u_skew_out_REG.d1 1 u_skew_out_REG.q 2 u_skew_out_REG.d2 2
    out_REG_1 3 out 4}
  set edges_back {u_skew_settled_REG.d1 1 u_skew_settled_REG.q 2
    u_skew_settled_REG.d2 2 settled_REG_1 3 settled_REG_2 4}
  set first "$turns.error_rounds == 0"
  set clk_turn "$turns.in_error_q && !$turns.tx_turn"
  foreach {flop edge} {u_skew_sync_2.d1 1 u_skew_sync_2.q 2 u_skew_sync_2.d2 2
      sync_1 3 sync_0 4} {
    set flop [stages $flop]
    if {$flop eq ""} { continue }
    crossing_fact turn_reset_[string map {. _} $flop] \
      "($first) && $turns.tx_edges < $edge && !($clk_turn) ||
        $tx_reset.$flop"
  }
  foreach {flop edge} $edges {
    set flop [stages $flop]
    if {$flop eq ""} { continue }
    set name [string map {. _} $flop]
    crossing_fact turn_there_$name "!($first) || !$side.txGate.cmd ||
      $turns.tx_edges < 4 + $edge && !($clk_turn) || $side.txGate.$flop"
    crossing_fact turn_shut_$name "$turns.error_rounds != 1 ||
      $turns.tx_edges < $edge && !($clk_turn) || !$side.txGate.$flop"
    crossing_fact turn_off_$name \
      "$turns.error_rounds != 2 || !$side.txGate.$flop"
  }
  foreach {flop edge} $edges_back {
    set flop [stages $flop]
    if {$flop eq ""} { continue }
    crossing_fact turn_back_[string map {. _} $flop] "!($first) ||
      !($clk_turn) || $turns.clk_edges < $edge || !$side.txGate.cmd ||
      $side.txGate.$flop"
  }
  crossing_fact turn_count "$turns.error_rounds < 3 &&
    (!$turns.tx_turn || $turns.clk_edges == 0)"
  crossing_fact turn_told "!($first) || !($clk_turn) ||
    $turns.clk_edges < 5 || !$side.txGate.cmd"
  crossing_fact turn_unasked "($first) || !$side.txGate.cmd"
  # RDI leaves Active only from the stall, also between two edges of clk
  crossing_fact left_in_stall "!u_fv.rdi_active_q || u_fv.rdi_active ||
    rdi_plStateSts == 4'hA || $left"
  crossing_fact shut_until_active \
    "u_fv.rdi_active_q || $turns.in_error_q || $off_txGate"
  foreach part {{round_\w+} full_stall_off none_wanted since_stall
      leaves_asked {leaves_back_\d} leaves_no_answer leaves_unheard
      full_known leaves_known {halted_(acked|leaving)} leaves_off irdy_from
      left_in_stall turn_count {turn_reset_\w+} {turn_there_\w+}
      {turn_(back_\w+|told)} turn_unasked {turn_shut_\w+} {turn_off_\w+}
      stall_unwanted} {
    lappend crossing "::assert_inv_$part\$"
  }
  prove_in_turn crossing 5m $crossing
}

prove_step sources 5m \
  [list {u_inv\.assert_(?:\w+_)?inv_(request_|completion_|buffer_|sends_)}] {}
# FDI input is followed register by register, as the tool doesn't find these
# facts alone with free clocks
prove_in_turn arrival 5m [list \
  {u_inv_arrival\.assert_(?:\w+_)?inv_(word|first|request|second|given_up)$} \
  {u_inv_arrival\.assert_adapter_inside_inv_ended$} \
      {u_inv_arrival\.assert_adapter_inside_inv_left$} \
  {u_inv_arrival\.assert_adapter_inside_inv_known$} \
      {u_inv_arrival\.assert_adapter_inside_inv_queued$}] \
  [list $sources]
prove_step fdi_puts 5m [list $fdi_puts] \
  [list $sources {u_inv_arrival\.assert_(?:\w+_)?inv_}]
prove_step fdi_queues 5m [list $fdi_queues] [list $fdi_puts] $fdi_queue_ports
prove_step rdi_puts 5m [list $rdi_puts] [list $sources $fdi_queues]
prove_step rdi_queues 5m [list $rdi_queues] [list $rdi_puts] $rdi_queue_ports
prove_step next 5m [list $next] [list $rdi_queues]
prove_step ports 10m [list $ports] [list $next] $queue_out

# The local requests, from the mailbox to the port
set away {}
foreach fact {sent buffer put queue next out} {
  lappend away "u_inv_away\\.assert_adapter_inside_inv_away_$fact\$"
}
prove_in_turn away 5m $away [list $sources $rdi_queues $next $ports]
prove_step mailbox_request_addressed_to_remote_registers 5m [list \
  {assert_mailbox_request_addressed_to_remote_registers$}] \
  [concat [list $ports $next] $away]

# Credits of the packets received on RDI, and the packets sent on to FDI.
# There is one credit count for all of them, so the counts of the queues, of the
# port and of the block have to agree.
set taken {u_inv_received\.assert_(?:\w+_)?inv_taken_}
set received {u_inv_received\.assert_(?:\w+_)?inv_\w+_(first|second|third|unused)$}
set held {u_inv_received\.assert_adapter_inside_inv_held_right$}
set queued {u_inv_received\.assert_adapter_inside_inv_requests_queued$}
set up_puts {u_inv_(up_\d|shared)\..*assert_(?:\w+_)?inv_put_}
set up_queues {u_inv_(up_\d|shared)\..*assert_adapter_inside_inv_queue_known$}
set unpaid {u_inv_received\..*inv_(credits_pending|unpaid_\w+)$}
prove_step taken 5m [list $taken] [list $ports]
prove_step received 5m [list $received] {}
prove_step held 5m [list $held] [list $received]
prove_step queued 5m [list $queued] [list $received $held]
prove_step up_puts 5m [list $up_puts] [concat $base [list $received $held]]
prove_step up_queues 5m [list $up_queues] [list $up_puts] $up_queue_ports

# The four credits of the remote. One step of the balance is also proven from
# any state.
set inside [list $sources $fdi_queues $rdi_queues $next $ports $received \
  $held $queued $taken $up_queues]
set gives {u_inv_remote\.assert_(?:\w+_)?inv_(buffer|out)_(gives|pays)$}
prove_step gives 5m [list $gives] $inside
# Local completions never have the status Stall, from the mailbox to the
# pins
set status {u_inv_status\.}
prove_step status_inv 5m [list $status] [concat $inside [list $gives]]
prove_step status 5m [list {assert_remote_requests_answer_status$}] \
  [concat $inside [list $gives $status]]
# With separate clocks a step has to be defined as one of clk
assert -name assert_inv_remote_stays {@(posedge clk) (!u_inv_remote.rst &&
  u_inv_remote.all_right && !u_fv.link_starts) ##1 !u_inv_remote.rst |->
    u_inv_remote.all_right}
set remote_stays {::assert_inv_remote_stays$}
lappend all_rules <embedded>::assert_inv_remote_stays
set stages {u_inv_remote\.assert_(?:\w+_)?inv_stage_}
prove_step stages 5m [list $stages] [concat $inside [list $gives]] {} 1
prove_step remote_stays 10m [list $remote_stays] \
  [concat $inside [list $gives $stages]] {} 1
# Without a Link all requests of the remote drain, one stage after the other, so
# a new Link starts with nothing inside
set free {u_inv_remote\.assert_adapter_inside_inv_low_free$}
set low {u_inv_remote\.assert_(?:\w+_)?inv_low_}
set dry [concat $inside [list $gives $stages $remote_stays]]
prove_step low 5m [list $free] $inside
prove_step low_takes 5m [list {u_inv_remote\.assert_adapter_inside_inv_low_takes$}] \
  [concat $dry [list $free]]
lappend dry $low
foreach part {queue shared answers} {
  set fact "u_inv_remote\\.assert_adapter_inside_inv_dry_$part\$"
  prove_step dry_$part 5m [list $fact] $dry
  lappend dry $fact
}
set late {u_inv_remote\.assert_adapter_inside_inv_late_answers$}
prove_step late_answers 5m [list $late] $dry
prove_step no_late_answer 5m [list {assert_d2d_adapter_no_late_answer$}] \
  [concat $inside [list $gives $late]]
set remote {u_inv_remote\.assert_(?:\w+_)?inv_(rise_empty|remote_most|remote_paid)$}
prove_step remote 10m [list $remote] $dry
lappend dry $remote
assert -name assert_inv_room_stays {@(posedge clk) (!u_inv_remote.rst &&
  u_inv_remote.all_right && u_inv_remote.has_room && !u_fv.link_starts) ##1
  !u_inv_remote.rst |-> u_inv_remote.has_room}
set room_stays {::assert_inv_room_stays$}
lappend all_rules <embedded>::assert_inv_room_stays
prove_step room_stays 10m [list $room_stays] \
  [concat $inside [list $gives $stages $remote]] {} 1
set room {u_inv_remote\.assert_adapter_inside_inv_remote_room$}
prove_step room 10m [list $room] [concat $dry [list $room_stays]]
prove_step none_extra 10m [list {assert_request_credits_none_extra$}] \
  [concat $dry [list $room]]

# Position of a request with the watched tag in the block. One clock of it
# is proven from any state for all its facts at once, as each depends on the
# others. The path of the other port is needed for the places that both share.
set shared_view {u_inv_shared_view\.assert_(?:\w+_)?inv_}
set way_port \
  {u_inv_way_\w+\..*assert_(?:\w+_)?inv_way_(arrives|arrived|dropped|returns)$}
set way_stays {u_inv_way_\w+\.g_right\[\d+\]\.assert_request_path_inv_way_stays$}
set way {u_inv_way_\w+\.g_right\[\d+\]\.assert_request_path_inv_way_right$}
set word_pending [list $sources $fdi_queues $rdi_queues $next $ports \
  $received $held $queued $remote $up_queues $shared_view \
  {u_inv_arrival\.assert_(?:\w+_)?inv_}]
# Rule and the path each define when the Link is present, with the same
# meaning. A Link that starts and ends at once has also ended in the next clock,
# as RDI leaves LinkError late and only for Reset.
foreach {name text} {
  here {u_fv.remote_waits == u_fv.u_remote_requests.link_here}
  stillborn {!u_inv_way_remote.stillborn || u_fv.link_ends}} {
  assert -name assert_inv_way_link_$name \
    "@(posedge clk) disable iff (u_fv.dom_rst) $text"
  lappend all_rules <embedded>::assert_inv_way_link_$name
}
set way_link {::assert_inv_way_link_}
prove_step way_link 5m [list $way_link] {}
lappend word_pending $way_link
prove_step shared_view 5m [list $shared_view] {}
prove_step way_port 15m [list $way_port] $word_pending
# Forty at a time, as the tool doesn't finish all at once with a free clk
proc prove_stays {name time wanted given} {
  set rules [lsort -dictionary [rules_named [list $wanted]]]
  for {set i 0} {$i < [llength $rules]} {incr i 40} {
    set some {}
    foreach p [lrange $rules $i $i+39] {
      lappend some "^[regsub -all {[].$<>[]} $p {\\&}]\$"
    }
    prove_step ${name}_$i $time $some $given {} 1
  }
}
prove_stays way_stays 10m $way_stays [concat $word_pending [list $way_port]]
set way_all {u_inv_way_\w+\.assert_request_path_inv_way_all$}
prove_step way_all 10m [list $way_all] [list $way_stays]
prove_step way_right 10m [list $way] [list $way_all]
# Content of each of these places, proven the same way on top of the path
set content_arrives {u_content\.assert_request_content_inv_content_arrives$}
set content_stays {u_content\.g_right\[\d+\]\.assert_request_content_inv_content_stays$}
set content {u_content\.g_right\[\d+\]\.assert_request_content_inv_content_right$}
set in_content [concat $word_pending [list $way_port $way]]
prove_step content_arrives 5m [list $content_arrives] $in_content
lappend in_content $content_arrives
prove_stays content_stays 10m $content_stays $in_content
set content_all {u_content\.assert_request_content_inv_content_all$}
prove_step content_all 10m [list $content_all] \
  [list $way $content_stays]
prove_step content_right 10m [list $content] [list $content_all]
lappend in_content $content
# Checker of the port and the helper each have their own list of what has to
# be refused. A separate step proves that they agree on the watched request.
foreach port {remote fdi} way {remote layer} {
  set refusal assert_inv_${port}_refusal
  assert -name $refusal "@(posedge clk) disable iff (dom_rst)
    !u_fv.u_${port}_registers.open ||
    u_fv.u_${port}_registers.has_to_refuse ==
      u_inv_way_$way.u_content.refused"
  lappend all_rules <embedded>::$refusal
  prove_step ${port}_refusal 10m [list "::$refusal\$"] $in_content
  lappend in_content "::$refusal\$"
}
# One rule at a time, separately for each port
set access {reaches_regs_once only_open_allowed_reaches_regs opcode_kind_unchanged \
  byte_enables_unchanged offset_matches_address write_data \
  success_only_after_clean_access abort_only_on_reg_error unsupported_has_reason \
  refused_gets_unsupported header_back enables_back answer_clean read_data}
foreach port {remote fdi} {
  foreach rule $access {
    prove_step ${port}_$rule 10m \
      [list "u_${port}_registers\\.assert_register_access_$rule\$"] $in_content
  }
}
# Completions on FDI. The checker of the port tracks the same request.
assert -name assert_inv_content_port {@(posedge clk) disable iff (dom_rst)
  u_fv.u_fdi_config.tracked_req_header == u_inv_way_layer.u_content.header}
lappend all_rules <embedded>::assert_inv_content_port
prove_step content_port 5m [list {::assert_inv_content_port$}] {}
lappend in_content {::assert_inv_content_port$}
foreach rule {completion_opcode completion_phases_without_gap completion_upper_data_zero \
    completion_control_parity completion_data_parity completion_reserved_bits_zero \
    completion_status_defined completion_only_for_pending_req \
    completion_byte_enables_match_req completion_length_matches_req \
    refusal_returns_req_header invalid_req_unsupported} {
  prove_step fcf_$rule 10m [list "assert_fdi_config_$rule\$"] $in_content
}
prove_step fcf_reset 5m [list {assert_fdi_config_completion_low_in_reset$}] {}
# Credits on both ports. The credits of the remote return with each answer,
# so none is missing once all answers are sent.
prove_step answer_asked 10m [list {assert_remote_requests_answer_requested$}] \
  [concat $word_pending [list $way_port $way]]
prove_step answer_starts 10m \
  [list {assert_remote_requests_start_requested$}] [list {u_inv\.} \
  {u_inv_arrival\.} {u_inv_received\.} {u_inv_remote\.} {u_inv_shared} \
  {u_inv_up_\d\..*_queue_known$} {u_inv_way_\w+\.} {::assert_inv_way_link_} \
  {assert_remote_requests_answer_requested$}]
prove_step all_back 5m [list {assert_request_credits_all_back$}] [list $remote]
set layer_credits {u_inv_layer_credits\.assert_layer_credits_inv_credits_kept$}
prove_step credits_kept 10m [list $layer_credits] $word_pending
prove_step credits_owed 10m [list {assert_fdi_config_credit_only_for_accepted_req$}] \
  [concat $word_pending [list $layer_credits]]

# Mailbox keeps a local request until it has been sent
set mine {u_inv_own\.assert_adapter_inside_inv_local_}
proc own_request {names} {
  return "u_inv_own\\.assert_adapter_inside_inv_local_([join $names |])\$"
}
prove_step mine 10m [list [own_request {waits reset}]] $dry
prove_step mine_queued 10m [list [own_request queued]] [concat $dry [list \
  [own_request {waits reset}]]]
prove_step mine_next 10m [list [own_request next]] [concat $dry [list \
  [own_request {waits reset queued}]]]
lappend dry $mine
# Sums of the credits depend on each other, and one step of them from any
# state shows that they stay correct. For this the port and the block have to
# agree on a packet with a bad header.
set in_words $rdi_node.deserializer
set counts {u_inv_received}
foreach {name path} {owed u_credit.credits_pending free port_credits pending pending \
    messages unpaid\[0\] requests unpaid\[1\] waiting_messages queued\[0\] \
    waiting_requests queued\[1\] new_message arrived\[0\] \
    new_request arrived\[1\]} {
  set sum_$name "32'($counts.$path)"
}
set under "$counts.packet_in_progress"
set under_opcode "$counts.under_way_opcode"
set message_opcodes "{5'h12, 5'h1b}"
set completion_opcodes "{5'h10, 5'h11, 5'h19}"
set last_opcode "u_inv.rx_packet_q\[1\]\[4:0\]"
set sums_right [join [list \
  "$sum_owed == $sum_messages +
    32'($under && ($under_opcode inside $message_opcodes))" \
  "$sum_pending + $sum_waiting_messages + $sum_waiting_requests +
    $sum_new_message + $sum_new_request == $sum_messages + $sum_requests" \
  "$sum_messages + $sum_requests + $sum_free +
    32'($under && !($under_opcode inside $completion_opcodes)) == 32" \
  "$sum_waiting_messages + $sum_new_message <= $sum_messages" \
  "$sum_waiting_requests + $sum_new_request <= $sum_requests" \
  "$counts.done_q == u_inv.rx_done_q\[1\]" \
  "$counts.arrived\[0\] == ($counts.done_q &&
    ($last_opcode inside $message_opcodes))" \
  "$counts.arrived\[1\] == ($counts.done_q &&
    !($last_opcode inside $message_opcodes) &&
    !($last_opcode inside $completion_opcodes))" \
  "!u_inv.rx_rest || $in_words.headerBad ||
    $in_words.headerIn && u_inv.rx_done_q\[1\]" \
  "!($in_words.headerBad && $in_words.inProgress &&
    $in_words.beatCounter >= 2'd2) || u_inv.rx_rest"] ") && ("]
assert -name assert_inv_unpaid_stays "@(posedge clk) (!$counts.rst &&
  !u_inv.rst && ($sums_right)) ##1 !$counts.rst && !u_inv.rst |->
    ($sums_right)"
lappend all_rules <embedded>::assert_inv_unpaid_stays
set unpaid_stays {::assert_inv_unpaid_stays$}
set in_port [list $ports $taken $received $held $queued]
prove_step unpaid_stays 5m [list $unpaid_stays] $in_port {} 1
prove_step unpaid 10m [list $unpaid] [concat $in_port [list $unpaid_stays]]
# No more credits are returned than packets were received, as the block counts
# them and at the pins
set due {u_inv_received\.assert_(?:\w+_)?inv_due_}
prove_step due_pulse 5m [list "${due}pulse\$"] $in_port
prove_step due_parts 5m [list "${due}(waiting|new|cleared)\$"] \
  [concat $in_port [list $unpaid]]
prove_step due_total 5m [list "${due}total\$"] \
  [concat $in_port [list $unpaid $due]]
set owed_there {u_inv_received\..*assert_adapter_inside_inv_pending_there$}
prove_step owed_there 5m [list $owed_there] [list $queued $unpaid $due]
prove_step port_no_excess 5m [list {assert_config_port_no_excess$}] \
  [list $ports $unpaid $owed_there]
# Nothing is sent without a credit, as counted at the pins
prove_step port_credit 5m [list {assert_config_port_credit_used_and_returned$}] \
  [list $ports $next $rdi_queues]
prove_step credit 10m [list \
    {u_credit\.g_adapter\.assert_message_credit_only_for_pending_message$}] \
  [list $taken $received $held $queued $unpaid]

# Message is accepted at once, so its credit is returned within a few cycles
set flows {u_inv_returns\.assert_adapter_inside_inv_shared_flows$}
set few {u_inv_returns\.assert_adapter_inside_inv_few_queued$}
lappend dry $queued $unpaid {u_credit\.g_adapter\.assert_message_credit_only_for_pending_message$}
prove_step flows 10m [list $flows] $dry
prove_step few 10m [list $few] [concat $dry [list $flows]]
lappend dry $flows $few
set credits [concat $dry [list $taken $received $held $ports {u_rx_port\.}]]
foreach part {wake wake_soon taken few asleep pays word asleep_load load in
    age} {
  set fact "u_inv_received\\.assert_adapter_inside_inv_quick_$part\$"
  prove_step quick_$part 5m [list $fact] $credits
  lappend credits $fact
}
prove_step in_time 10m [list {u_credit\.g_adapter\.assert_message_credit_returned_within_limit$}] \
  $credits
# Age of a credit would reach the limit if it never returned, whatever the
# block does then
set open {}
foreach net {credit_return credit_for_message message done packet packet_in_progress
    under_way_opcode queue_in queue_out maybe_full puts takes awake
    port_credits} {
  lappend open u_inv_received.$net
}
prove_small credit_comes 10m [list {assert_adapter_inside_inv_credit_comes$}] \
  [list $owed_there {assert_message_credit_(only_for_pending_message|returned_within_limit)$} \
    {u_inv_received\.assert_(?:\w+_)?inv_(quick_age|quick_load|unpaid_same)$}] {} $open
# Every credit also returns at the pins
prove_step port_returns 5m [list {assert_config_port_credit_returns$}] \
  [list $ports $unpaid $owed_there {u_inv_received\.assert_(?:\w+_)?inv_quick_}]

# Credit of a request is returned before its answer starts
foreach part {good awake starts context same ends} {
  set fact "u_inv_paid\\.assert_adapter_inside_inv_paid_$part\$"
  prove_step paid_$part 5m [list $fact] $credits
  lappend credits $fact
}
prove_step paid_owed 5m [list {assert_completion_credit_only_for_pending_request$}] $credits
prove_step paid_inside 10m [list {u_inv_paid\.assert_adapter_inside_inv_paid_inside$}] $credits
lappend credits {u_inv_paid\.assert_adapter_inside_inv_paid_inside$}
prove_step paid_first 10m [list {u_inv_paid\.assert_(?:\w+_)?inv_paid_(open|but_one)$} \
  {assert_completion_credit_returned_before_completion$}] $credits

# Without a Link every packet of the old one gets its credit back after some
# time
set back [list {u_inv_received\.} {u_inv_remote\.} {u_inv_back\.} \
  {u_rx_port\.}]
prove_step back_owed 10m [list {u_inv_back\.assert_adapter_inside_inv_back_pending$}] $back
prove_step back_old 10m [list {u_inv_back\.assert_adapter_inside_inv_back_stale$}] $back
prove_step back 10m [list {u_reset_credits\.}] $back

# Link manager, for the messages that start and end
prove_step arrived 10m [list $arrived] [list $ports] $queue_out
prove_step hears 10m [list $hears] [list $ports $next $arrived] $queue_out
prove_step flags 5m $flags [list $ports $hears]
prove_step drops 10m \
  [list {u_inv_messages\.assert_adapter_inside_inv_(drop_next|drop_stale|next_true)$}] $base
prove_step drop_active 5m [list {u_inv_messages\.assert_adapter_inside_inv_drop_active$}] \
  $base
prove_step moves 10m $moves $base
# One step of it is proven from any state, which is much faster
set filled {u_inv_messages\..*assert_(?:\w+_)?inv_filled_(stays|right)$}
prove_step filled_stays 10m \
  [list {u_inv_messages\..*assert_adapter_inside_inv_filled_stays$}] $moves {} 1
prove_step filled_right 5m \
  [list {u_inv_messages\..*assert_adapter_inside_inv_filled_right$}] [list $filled]
set stays {::assert_inv_queue_stays_\d+$}
for {set part 0} {$part < 50} {incr part} {
  assert -name assert_inv_queue_stays_$part "@(posedge clk)
    (!u_inv_messages.rst && u_inv_messages.all_right) ##1
      !u_inv_messages.rst |-> u_inv_messages.right\[$part\]"
  lappend all_rules <embedded>::assert_inv_queue_stays_$part
}
# Sender may do anything here that the facts on its flags allow
set sender {dut.linkManager.io_sb_snd_valid dut.linkManager.io_sb_snd_bits}
foreach flag {{} _1 _2 _3 _4} {
  lappend sender dut.linkManager.requester.waiting$flag
}
foreach flag {{} _1 _2 _3 _4 _5 _6} {
  lappend sender dut.linkManager.responder.waiting$flag
}
lappend sender dut.linkManager.initSM.waiting
# Write adds one kind, and a read removes one. A step of the count then only
# has to add or subtract one.
set in_queue u_inv_messages
foreach {name moves_one} [list \
  put "!$in_queue.puts || \$onehot($in_queue.put_kind) &&
    ($in_queue.put_kind & $in_queue.queued) == '0" \
  take "!$in_queue.takes || \$onehot($in_queue.take_kind) &&
    ($in_queue.take_kind & ~$in_queue.queued) == '0"] {
  assert -name assert_inv_count_$name "@(posedge clk)
    !$in_queue.rst && $in_queue.all_right |-> ($moves_one)"
  lappend all_rules <embedded>::assert_inv_count_$name
}
set count_kinds {::assert_inv_count_(put|take)$}
set in_stays [concat $moves [list $sources $fdi_puts $fdi_queues $rdi_puts \
  $rdi_queues $next $ports $filled]]
prove_step count_kinds 5m [list $count_kinds] $in_stays $sender 1
prove_step stays 15m [list $stays] [concat $in_stays [list $count_kinds]] \
  $sender 1
prove_step queue 20m [list $queue] [concat $base [list $stays $filled]]
# Of the local requests for Active, LinkReset and Disabled only one is being
# sent or waits for its answer. A request that is open on the pins is open
# inside, so none starts then.
set one {u_inv_one\.}
prove_step one_up 5m [list "${one}assert_adapter_inside_inv_open_in_up$"] {}
prove_step one_ask 10m [list "${one}assert_adapter_inside_inv_one_request$"] \
  [concat $base [list "${one}assert_adapter_inside_inv_open_in_up$"]]
prove_step one_sent 10m [list "${one}assert_adapter_inside_inv_sent_is_out$"] \
  $base
# While a request is being sent or waits for its answer, the Requester holds no
# flags of another one, and none at all with RDI down
set requester dut.linkManager.requester
set down_out {(u_inv_one.out[2:1] | u_inv_one.left[1][2:1] |
  u_inv_one.left[2][2:1])}
inside_fact request_sent_first "
  (!$requester.leftReqActive || $requester.sentReqActive) &&
  (!$requester.rcvdRspActive || $requester.sentReqActive) &&
  (!$requester.leftReqDisable || $requester.sentReqDisable) &&
  (!$requester.leftReqLinkReset || $requester.sentReqLinkReset)"
inside_fact request_one_awaited "\$onehot0({$requester.awaitingActive,
  $requester.awaitingLinkReset, $requester.awaitingDisable})"
inside_fact request_alone_waits "(u_inv_one.waiting\[2:1\] == '0 ||
  !$requester.awaitingActive && !$requester.stale) &&
  !(u_inv_one.waiting\[1\] && $requester.awaitingDisable) &&
  !(u_inv_one.waiting\[2\] && $requester.awaitingLinkReset)"
inside_fact request_alone_out "$down_out == '0 ||
  !$requester.openReqActive && !$requester.stale"
inside_fact request_none_down "
  !(u_fv.u_state.rdi_sts_q inside {4'h0, 4'h9, 4'hA, 4'hC} ||
    u_fv.u_state.fdi_sts_q == 4'hA) ||
  !$requester.leftReqDisable && !$requester.sentReqDisable &&
  !$requester.leftReqLinkReset && !$requester.sentReqLinkReset"
foreach {state i} {LinkReset 1 Disable 2} {
  set on_its_way "(u_inv_one.waiting\[$i\] || u_inv_one.out\[$i\] ||
    u_inv_one.left\[1\]\[$i\] || u_inv_one.left\[2\]\[$i\])"
  set unanswered "!$requester.leftReq$state && !$requester.rcvdRsp$state"
  inside_fact request_new_[string tolower $state] "
    ($requester.sentReq$state || $unanswered) &&
    (!$on_its_way || $unanswered && !($requester.sentReqActive &&
      !$requester.rcvdRspActive && $requester.sentReq$state))"
}
# Requester drops a request to go down when the Link ends. The packet may
# still be in flight then, but only with RDI down and for a few clocks.
set rdi_phy u_fv.u_rdi_phy
set low_for u_inv_messages.low_for
inside_fact link_low_time "$rdi_phy.inband_pres == u_inv_one.inband_pres &&
  ($rdi_phy.inband_pres ? !$rdi_phy.inband_pres_q || $low_for == 0 :
    ($rdi_phy.inband_pres_low_cycles == 0 || $low_for != 0) &&
    ($rdi_phy.rdi_state != 4'h0 || $low_for == 7 ||
      $rdi_phy.inband_pres_low_cycles <= $low_for))"
foreach {state i} {LinkReset 1 Disable 2} {
  set on_its_way "(u_inv_one.waiting\[$i\] || u_inv_one.out\[$i\] ||
    u_inv_one.left\[1\]\[$i\] || u_inv_one.left\[2\]\[$i\])"
  set most_low "(u_inv_one.waiting\[$i\] ? 0 : u_inv_one.out\[$i\] ? 1 :
    u_inv_one.left\[1\]\[$i\] ? 2 : 4)"
  inside_fact request_forgotten_[string tolower $state] "
    $requester.sentReq$state || !$on_its_way ||
    $requester.io_clearDown && !($rdi_phy.rdi_state inside {4'h1, 4'hB}) &&
    ($rdi_phy.inband_pres || $low_for <= $most_low) &&
    (!$rdi_phy.inband_pres_is_new ||
      $rdi_phy.rdi_state_q inside {4'h9, 4'hA, 4'hC})" $on_clk
}
set for_requests [concat $base [list \
  "${one}assert_adapter_inside_inv_(one_request|open_in_up|sent_is_out)$"]]
prove_step link_low 5m [list {::assert_inv_link_low_time$}] $base
lappend for_requests {::assert_inv_link_low_time$}
prove_step request_marks 5m [list {::assert_inv_request_(?!forgotten)}] \
  $for_requests
lappend for_requests {::assert_inv_request_(?!forgotten)}
prove_step request_forgotten 5m [list {::assert_inv_request_forgotten_}] \
  $for_requests
prove_step one_open 20m [list "${one}assert_adapter_inside_inv_open_inside$"] \
  [concat $for_requests [list {::assert_inv_request_}]]
prove_step one_start 10m [list "${one}assert_adapter_inside_inv_none_at_start$"] \
  [concat $base [list "${one}assert_adapter_inside_inv_(one_request|open_in_up|open_inside)$"]]
prove_step one_known 10m [list "${one}assert_adapter_inside_inv_known_open$"] \
  [concat $base [list "${one}assert_adapter_inside_inv_sent_is_out$"]]
prove_step one_way 10m [list "${one}assert_adapter_inside_inv_none_while_out$" \
  "${one}assert_adapter_inside_inv_began_with_none$"] [concat $base [list $one]]
prove_step one_request 15m [list {assert_adapter_handshake_one_request$}] \
  [concat $base [list $one]]
# Timer of a request to go down runs while the Link is present
prove_step alive_marks 5m [list "${one}assert_adapter_inside_inv_alive_marks$"] $base
prove_step alive_both 10m [list "${one}assert_adapter_inside_inv_alive_not_both$"] \
  [concat $base [list $one]]
prove_step alive_time 10m [list "${one}assert_adapter_inside_inv_alive_time_runs$"] \
  [concat $base [list $one]]
# Agreement to go down is registered inside as it appears on the pins, and
# ends each timer that only counts for Active
set agreed {u_inv_agreed\.}
prove_step agreed_quiet 5m [list "${agreed}assert_adapter_inside_inv_time_when_up$" \
  "${agreed}assert_(?:\\w+_)?inv_(no_time_at_end|down_ends_times|state_known)$"] {}
prove_step agreed_waits 10m [list "${agreed}assert_adapter_inside_inv_waiting_known$"] $base
prove_step agreed_stays 10m [list "${agreed}assert_adapter_inside_inv_known_stays$"] \
  [concat $base [list $agreed]]
prove_step agreed_out 10m [list "${agreed}assert_adapter_inside_inv_out_known$"] \
  [concat $base [list $agreed]]
prove_step agreed_answer 5m [list "${agreed}assert_adapter_inside_inv_answer_known$"] \
  [concat $base [list $agreed]]
prove_step agreed_theirs 10m [list "${agreed}assert_adapter_inside_inv_remote_(follows|known)"] \
  [concat $base [list $one $agreed]]
prove_step no_active_time 15m \
  [list {assert_adapter_handshake_no_active_timeout_(after_answer|down)$}] [list $agreed]
# Only one message of a kind waits at a time, so the message that starts is the
# one that was sent last. No message starts because `pl_inband_pres` rose in
# LinkError.
set waiting {u_inv_link\..*assert_adapter_inside_inv_waiting_new$}
set started {u_inv_link\..*assert_adapter_inside_inv_started_new$}
set caps {u_exchange\.assert_adapter_exchange_(no_second|one_caps|sent_once)$}
prove_step waiting 5m [list $waiting] $base
prove_step started 5m [list $started] [concat $base [list $waiting]]
prove_step flag_true 5m [list {u_inv_messages\.assert_adapter_inside_inv_awaited_true$}] $base
# Waiting message leaves within a number of clocks in which RDI is up, a
# credit is available and the clock handshake is acknowledged. It is therefore
# sent eventually if these clocks occur.
set waits {u_inv_wait\.}
set head "${waits}assert_adapter_inside_inv_head_moves$"
set ahead "${waits}.*assert_adapter_inside_inv_ahead$"
set waited "${waits}.*assert_adapter_inside_inv_waited$"
set in_wait [concat $base [list $waiting $filled]]
prove_step wait_ahead 10m [list $ahead] $in_wait
prove_step wait_head 20m [list $head] $in_wait
prove_step wait_buffer 10m [list "${waits}.*assert_adapter_inside_inv_in_buffer$"] $in_wait
prove_step wait_each 10m [list $waited] [concat $in_wait [list $head $ahead]]
prove_step wait_most 10m [list "${waits}.*assert_adapter_inside_inv_out_in_time$"] \
  [list $head $ahead $waited]
prove_step wait_first 5m [list "${waits}.*assert_adapter_inside_inv_first_starts$"] $in_wait
prove_step wait_where 10m [list "${waits}.*assert_adapter_inside_inv_pending_where$"] $in_wait
prove_step wait_so_far 10m [list "${waits}.*assert_adapter_inside_inv_pending_so_far$"] \
  [concat $in_wait [list $head $ahead $waited \
    "${waits}.*assert_adapter_inside_inv_(first_starts|in_buffer|out_in_time|pending_where)$"]]
prove_step wait_owed 5m [list "${waits}.*assert_adapter_inside_inv_pending_in_time$"] \
  [list "${waits}.*assert_adapter_inside_inv_(in_buffer|out_in_time|pending_so_far)$"]
prove_step false_start 10m [list \
    {u_exchange\.assert_adapter_exchange_false_start_(no_result|no_timeout|not_shown|silent)}] \
  [concat $base [list $waiting $started]]
# Messages that the sender has marked as sent, against those that still wait
set link_there {rdi_plInbandPres && u_inv.rdi_up && u_inv_messages.was_up}
inside_fact flag_response_waits {u_inv.rsp_sent[0] && !u_inv.rsp_left[0] &&
  u_inv.rdi_up |-> u_inv_messages.flags[5]} $on_clk
inside_fact flag_request_waits {u_inv_messages.flags[0] && u_inv.rdi_up |->
  !u_inv.req_left[0]} $on_clk
inside_fact flag_linkreset_waits {u_inv_messages.flags[6] && u_inv.rdi_up |->
  !u_inv.rsp_left[1]} $on_clk
inside_fact flag_disabled_waits {u_inv_messages.flags[7] && u_inv.rdi_up |->
  !u_inv.rsp_left[2]} $on_clk
inside_fact flag_linkreset_asked "$link_there && u_inv.req_sent\[1\] &&
  !u_inv.req_left\[1\] |-> u_inv_messages.flags\[1\]" $on_clk
inside_fact flag_disabled_asked "$link_there && u_inv.req_sent\[2\] &&
  !u_inv.req_left\[2\] |-> u_inv_messages.flags\[2\]" $on_clk
inside_fact flag_old_response {dut.linkManager.responder.stale |->
  u_inv_messages.flags[5]} $on_clk
inside_fact stale_request {dut.linkManager.requester.stale |->
  u_inv_messages.flags[0]} $on_clk
inside_fact stale_not_left "$link_there && dut.linkManager.requester.stale |->
  !u_inv.req_left\[0\]" $on_clk
inside_fact stale_or_sent "$link_there && u_inv_messages.flags\[0\] |->
  u_inv.req_sent\[0\] || dut.linkManager.requester.stale" $on_clk
inside_fact stale_none_sent "$link_there && u_inv.req_sent\[0\] &&
  !u_inv.req_left\[0\] |-> u_inv_messages.flags\[0\]" $on_clk
set sent_marks {::assert_inv_(flag|stale)_}
set for_marks [concat $base [list $waiting $started $arrived $filled \
  {u_inv_messages\.assert_adapter_inside_inv_awaited_true$}]]
prove_step marks 10m [list {::assert_inv_flag_}] \
  $for_marks
prove_step stale 10m [list {::assert_inv_stale_}] \
  [concat $for_marks [list $sent_marks]]
prove_step rounds 40m [list $rounds] [concat $base [list $sent_marks]]
prove_step in_active 10m [list {u_inv\.assert_adapter_inside_inv_resp_in_active$}] \
  [concat $base [list $rounds $sent_marks]]
# Local Active response is in the queue, is being sent or was just sent, and
# each round has one. A response that started while FDI was in Active belongs to
# the old round. The block drops its flags only when FDI is in Retrain too.
set answer_waits \
  {(u_inv_messages.buffer_kind[5] || u_inv_messages.queued[5])}
set answer_goes {u_inv_messages.out_kind[5]}
foreach i {1 2} {
  set answer_out_$i "(u_inv.tx_done_q\[$i\] &&
    {u_inv.tx_packet_q\[$i\]\[4:0\], u_inv.tx_packet_q\[$i\]\[21:14\],
     u_inv.tx_packet_q\[$i\]\[39:32\]} == {5'h12, 8'h04, 8'h01})"
}
set rdi_lives "(rdi_plInbandPres && rdi_plStateSts inside {4'h1, 4'hB})"
set both_live "($rdi_lives && fdi_plStateSts inside {4'h0, 4'h1, 4'h3, 4'hB})"
set twice_live "$both_live && \$past($both_live)"
set long_live "$twice_live && \$past($both_live, 2)"
inside_fact active_asked {u_fv.their_request_open |-> u_fv.round_req_got} \
  $on_clk
inside_fact active_one_way "\$onehot0({$answer_waits, $answer_goes,
  $answer_out_1, $answer_out_2})" $on_clk
inside_fact active_on_way "u_inv.rsp_sent\[0\] && !u_inv.rsp_left\[0\] |->
  $answer_waits || $answer_goes || $answer_out_1 || $answer_out_2" $on_clk
inside_fact active_over_when "$rdi_lives |-> dut.linkManager.activeAnswerOver ==
  (rdi_plStateSts == 4'hB && fdi_plStateSts == 4'hB &&
   !dut.linkManager.rdiBack)" $on_clk
inside_fact active_over {dut.linkManager.activeAnswerOver &&
  u_inv.rsp_left[0] |=> !u_inv.rsp_left[0] && !u_inv.rsp_sent[0]} $on_clk
inside_fact active_one_round {!(u_fv.answer_spent && u_fv.round_rsp_sent)} \
  $on_clk
inside_fact active_left_sent {u_inv.rsp_left[0] |-> u_inv.rsp_sent[0]} $on_clk
inside_fact active_there_sent "$twice_live &&
  ($answer_waits || $answer_goes || $answer_out_1) |-> u_inv.rsp_sent\[0\]" \
  $on_clk
inside_fact active_reset_empty "rdi_plStateSts == 4'h0 && rdi_plInbandPres |->
  !$answer_waits && !$answer_goes" $on_clk
inside_fact active_one_there "$both_live |->
  !(u_inv_messages.buffer_kind\[5\] && $answer_goes)" $on_clk
inside_fact active_request_in "$long_live && u_fv.their_request_open &&
  \$past(u_fv.their_request_open, 2) |-> u_inv.req_received\[0\]" $on_clk
inside_fact active_rdi_back "fdi_plStateSts == 4'h0 && $rdi_lives &&
  \$past($rdi_lives) |-> dut.linkManager.rdiBack" $on_clk
inside_fact active_fresh "fdi_plStateSts == 4'h0 && $rdi_lives &&
  u_fv.round_rsp_sent |-> !u_fv.active_since_start &&
    !u_fv.active_since_answer" $on_clk
inside_fact active_sent_got {rdi_plInbandPres && $past(rdi_plInbandPres) &&
  u_fv.round_rsp_sent |-> u_fv.round_req_got} $on_clk
inside_fact active_got_or_spent "$long_live && u_inv.req_received\[0\] |->
  u_fv.round_req_got || u_fv.answer_spent" $on_clk
inside_fact active_got_stays {(u_fv.round_req_got || u_fv.answer_spent) &&
  rdi_plInbandPres && rdi_plStateSts inside {4'h1, 4'h3, 4'hB} ##1
  rdi_plInbandPres && rdi_plStateSts inside {4'h1, 4'h3, 4'hB} |->
    u_fv.round_req_got || u_fv.answer_spent} $on_clk
# Request of the remote on the pins, against the flags of the sender for it,
# which follow two clocks later. The facts that don't need the message in flight
# are proven first.
set sender dut.linkManager.responder
set link_known "(rdi_plInbandPres && !u_fv.rdi_is_down &&
  (u_inv.rdi_up || u_fv.reset_cycles >= 4))"
set link_stays {(rdi_plInbandPres && !u_fv.rdi_is_down)}
set link_long "($link_stays && \$past($link_stays) && \$past($link_stays, 2))"
set asked_long {(u_fv.their_request_open && $past(u_fv.their_request_open) &&
  $past(u_fv.their_request_open, 2))}
set just_came {($past(u_fv.rx_req_active) || $past(u_fv.rx_req_active, 2))}
set noted {u_inv_messages.flags[5]}
foreach {name text} [subst -nocommands {
  seen_stale {$link_there && $sender.stale |-> !$sender.rspActiveLeft}
  seen_empty {u_fv.reset_cycles >= 4 |-> u_inv_messages.flags == '0 &&
    u_inv_messages.queued == '0 && !$sender.rspActiveSent &&
    !$sender.rspActiveLeft && !$sender.stale}
  seen_known {$link_long && $asked_long |->
    $sender.reqActiveRcvd && !$sender.rspActiveLeft}
  seen_left {$link_long && $sender.rspActiveLeft |->
    !\$past(u_fv.their_request_open, 2)}
  seen_sent {$link_there && $sender.rspActiveLeft |-> $sender.rspActiveSent}
  seen_same {$link_stays && u_fv.their_request_open &&
    \$past(u_fv.their_request_open) |-> u_fv.u_remote.request_open &&
      u_fv.u_remote.request_answer == 8'h01}
  seen_first {$sender.rspActiveSent |-> $sender.reqActiveRcvd}
  left {$link_known && $sender.rspActiveLeft |->
    !u_fv.their_request_open || $just_came}
  waits {$link_known && $sender.reqActiveRcvd && !$sender.rspActiveSent &&
    !$sender.stale |-> u_fv.their_request_open && !$just_came}
  known {$link_known && u_fv.their_request_open && !$just_came |->
    $sender.reqActiveRcvd && !$sender.rspActiveLeft || $sender.stale}
  gone_1 {$link_there && u_inv_messages.left_kind_1[5] |->
    !u_fv.their_request_open}
  gone_2 {$link_there && u_inv_messages.left_kind_2[5] |->
    !u_fv.their_request_open || \$past(u_fv.rx_req_active)}
  on_way {$link_there && $noted && !u_inv_messages.left_kind_1[5] &&
    !u_inv_messages.left_kind_2[5] |->
    u_fv.their_request_open && !$just_came}
  noted {$link_there && $noted |-> $sender.rspActiveSent || $sender.stale}
  noted_new {$link_there && $noted && !$sender.stale |->
    $sender.rspActiveSent && !$sender.rspActiveLeft}
  stale_sent {$link_known && $sender.stale && $sender.reqActiveRcvd |->
    $sender.rspActiveSent}
}] { inside_fact their_ask_$name $text $on_clk }
set word_pending {::assert_inv_(active|their_ask)_}
set for_round [concat $base [list $rounds $response $sent_marks $word_pending \
  $waiting $started]]
set engines {-engine_mode {Hp Mp AM}}
prove_step their_ask_seen 10m [list {::assert_inv_their_ask_seen_}] $for_marks
prove_step their_ask 10m [list {::assert_inv_their_ask_(?!seen_)}] \
  [concat $for_marks [list $sent_marks {::assert_inv_their_ask_seen_}]]
set engines {}
prove_step active_way 10m \
  [list {::assert_inv_active_(asked|one_way|on_way|over_when|rdi_back)$}] \
  $for_round
prove_step active_over 10m \
  [list {::assert_inv_active_(over|one_round|left_sent|reset_empty)$}] \
  $for_round
prove_step active_there 15m \
  [list {::assert_inv_active_(there_sent|one_there|request_in)$} \
    {::assert_inv_active_(fresh|sent_got)$}] $for_round
prove_step response 15m [list $response] $for_round

# Tag of a local request, from its commit until its completion has arrived.
# The rule needs all of these facts, and each needs a few of the ones before.
set tags [list {u_inv\.} {u_inv_away\.} {u_inv_rdi_} {u_inv_own\.} \
  {u_inv_tags\.} {assert_adapter_inside_inv_out_steady$} {::assert_inv_taken_in_}]
# Deserializer has a flag for a packet that is to be dropped. It falls when
# the next packet starts, so it isn't high while an answer to an open request
# arrives. The flag for a bad header stays high as long as that header is held.
set head_known "($in_words.dataReg_0\[4:0\] inside {5'h12, 5'h1B, 5'h0,
  5'h1, 5'h2, 5'h3, 5'h4, 5'h5, 5'h8, 5'h9, 5'hA, 5'hB, 5'hC, 5'hD, 5'h10,
  5'h11, 5'h19})"
set an_answer "($in_words.dataReg_0\[4:0\] inside {5'h10, 5'h11, 5'h19})"
set parity_right "($in_words.dataReg_1\[30\] ==
  ^{$in_words.dataReg_1\[29:0\], $in_words.dataReg_0})"
foreach {name text} [subst -nocommands {
  bad_header {$in_words.headerBad && $in_words.inProgress &&
    $in_words.beatCounter != 2'd1 |-> !$parity_right || !$head_known}
  bad_when {$in_words.headerBad |-> !$in_words.headerIn &&
    $in_words.beatCounter inside {2'd0, 2'd3}}
  thrown_when {$in_words.invalidatePacket |->
    $in_words.beatCounter != '0 || $in_words.io_out_valid ||
    $in_words.packetEnded}
  thrown_unasked {u_inv_tags.rx_word != '0 && $in_words.invalidatePacket &&
    $an_answer && u_fv.rdi_up |-> !u_inv_tags.after_open}
  thrown_word {$in_words.inProgress && $in_words.invalidatePacket &&
    $in_words.beatCounter != '0 && $an_answer |->
    !u_inv_tags.after_open || !u_fv.rdi_up}
  thrown_idle {!$in_words.inProgress && $in_words.beatCounter == '0 &&
    !$in_words.io_out_valid |-> !$in_words.invalidatePacket ||
    $in_words.packetEnded}
  thrown_first {u_inv_tags.rx_word == 2'd1 && u_fv.rdi_up &&
    rdi_plInbandPres && \$past(u_fv.rdi_up && rdi_plInbandPres) &&
    $an_answer |-> !$in_words.invalidatePacket || !u_inv_tags.after_open}
}] {
  assert -name assert_inv_taken_in_$name \
    "@(posedge clk) disable iff (u_fv.rst_checks) $text"
  lappend all_rules <embedded>::assert_inv_taken_in_$name
}
prove_step tag_plain 10m [list {u_inv_away\.assert_(?:\w+_)?inv_plain_}] $tags
foreach {name part} {
  path tag_start|tag_buffer|tag_queue|tag_commit
  midway tag_midway whole tag_whole way tag_leaves|tag_left kind tag_kind
  hears tag_receives comes tag_comes
  begins tag_begins cut tag_cut link tag_link reset tag_reset|tag_apart
  since tag_since|tag_since_words gap tag_gap own tag_own held tag_held
  known tag_out_known|tag_gone
  passed tag_passed_over|tag_passed_over_later
  counted tag_counted heard tag_received freed tag_freed completed tag_completed
} {
  if {$name eq "heard"} {
    prove_step taken_bad 10m [list {::assert_inv_taken_in_bad_}] $tags
    prove_step taken_thrown 10m [list {::assert_inv_taken_in_thrown_}] $tags
  }
  prove_step tag_$name 10m \
    [list "u_inv_tags\\..*assert_(?:\\w+_)?inv_(?:$part)\$"] $tags
}
# Rule leaves out a request that began before RESET, so none may begin in
# RESET
prove_step stops 10m [list {assert_register_req_none_(in_reset_state|while_link_down)$}] $tags
prove_step tag_unique 10m [list {assert_mailbox_request_tag_unique$}] $tags
prove_step tag_any 10m \
  [list {u_inv_tags\.assert_(?:\w+_)?inv_tag_(any_left|one_left)$}] $tags
prove_step tag_all_stay 10m \
  [list {u_inv_tags\..*assert_adapter_inside_inv_tag_all_stay$}] $tags {} 1
# One of these has a step that no run reaches, so it is also proven from reset
prove_step tag_all_stays 10m \
  [list {u_inv_tags\..*assert_adapter_inside_inv_tag_all_stay$}] $tags
prove_step tag_all 10m [list {u_inv_tags\..*assert_adapter_inside_inv_tag_all$}] $tags

# Answer to the request of the mailbox, from the pins to the software
# registers. The header of the request is followed to the pins first.
set mine [concat $tags [list {u_inv_mine\.} \
  {assert_mailbox_request_(addressed_\w+|end_held|end_requested|one_at_a_time|tag_unique)$}]]
foreach {name part} {
  arrives local_arrives there local_there same local_same whole local_whole fires local_fires
  built local_built|local_carried committed local_committed|local_sent waits \
      local_waits|local_stands
} {
  prove_step mine_$name 10m \
    [list "u_inv_mine\\.assert_(?:\\w+_)?inv_(?:$part)\$"] $mine
}
# Header one byte at a time, as the mailbox stores it. While the mailbox
# waits, the packet in flight is its own, and another one with the watched byte
# enables is one of the shared ones. The path facts and this last fact depend on
# each other, so one step of all of them is proven from any state.
set box u_inv_mine
set its_two "(!($box.state == 1 && $box.its_alike && $box.on_path &&
  $box.path_packet\[17:14\] == $box.watched_enables) || $box.shared)"
set its_own "(!($box.state == 2 && $box.on_path) ||
  $box.path_packet\[61:0\] == $box.next_header\[61:0\])"
foreach {name text} [subst -nocommands {
  enter {$box.state == 2 && \$past($box.state) != 2 |-> \$past($box.fires)}
  one_path {$box.state == 1 && $box.on_path |-> !$box.fires}
  path_stays {$its_own |=> $its_own}
  path {$its_own}
  meant {$box.waits |-> $box.meant\[17:14\] == $box.watched_enables}
  alike {$box.waits && $box.state != 4 |->
    $box.its_enables\[3:0\] == $box.watched_enables}
  two_stays {&$box.way_right && $its_two |=> $its_two}
  ways_stay {&$box.way_right && $its_two |=> &$box.way_right}
  ways {&$box.way_right && $its_two}
}] {
  assert -name assert_inv_its_$name \
    "@(posedge clk) disable iff ($box.rst) $text"
  lappend all_rules <embedded>::assert_inv_its_$name
}
for {set byte 0} {$byte < 8} {incr byte} {
  set its_top [expr {$byte == 7 ? 61 : 8 * $byte + 7}]
  set its_bits "\[$its_top:[expr {8 * $byte}]\]"
  assert -name assert_inv_its_next_$byte "@(posedge clk) disable iff
    ($box.rst) $box.fires |=>
      $box.next_header$its_bits == \$past($box.next_header$its_bits)"
  assert -name assert_inv_its_kept_$byte "@(posedge clk) disable iff
    ($box.rst) $box.state == 3 && \$past($box.state) == 2 |->
      $box.its_header$its_bits == \$past($box.next_header$its_bits)"
  lappend all_rules <embedded>::assert_inv_its_next_$byte \
    <embedded>::assert_inv_its_kept_$byte
}
set mine [concat $mine [list {::assert_inv_its_}]]
foreach name {enter next kept one_path} {
  prove_step its_$name 5m [list "::assert_inv_its_${name}(_\\d)?\$"] $mine
}
prove_step its_path_stays 5m [list {::assert_inv_its_path_stays$}] $mine {} 1
prove_step its_path 5m [list {::assert_inv_its_path$}] $mine
prove_step mine_moved 5m [list {u_inv_mine\.assert_adapter_inside_inv_local_moved$}] $mine
foreach name {meant alike} {
  prove_step its_$name 5m [list "::assert_inv_its_$name\$"] $mine
}
prove_step its_step 5m [list {::assert_inv_its_(two_stays|ways_stay)$}] $mine \
  {} 1
prove_step its_steps 10m [list {::assert_inv_its_(two_stays|ways_stay)$}] $mine
prove_step its_ways 5m [list {::assert_inv_its_ways$}] $mine
foreach part {way_stays way} {
  prove_step mine_$part 5m [list "u_inv_mine\\..*assert_adapter_inside_inv_local_$part\$"] \
    $mine
}
foreach {name part} {
  lost local_lost|local_cut|local_midway early local_early last local_last alone local_alone \
      tag_free local_tag_free
  open local_open|local_after stood local_stood heard local_received later local_received_later
  dropped local_dropped matches local_matches counted local_counted counts local_counts
  for_it local_for_it fields_next local_fields_next fields_out local_fields_out fields local_fields
  hit local_hit hit_clean local_hit_clean clean_ago local_clean_ago clean local_clean kept \
      local_kept
  success local_success
} {
  prove_step mine_$name 5m \
    [list "u_inv_mine\\..*assert_(?:\\w+_)?inv_(?:$part)\$"] $mine
}
# Timer starts once the request has left, so it is behind the time of the
# checker
set timer [concat $mine [list {u_inv_timer\.}]]
foreach {name part} {
  out timer_out inside timer_inside path_tag timer_path_tag
  out_tag timer_out_tag hears timer_receives held_for timer_held_for
  let_go handed_over_leaves|timer_let_go|timer_held_at_0
  waits timer_waits anew timer_anew behind timer_behind
} {
  prove_step timer_$name 10m \
    [list "u_inv_timer\\..*assert_(?:\\w+_)?inv_(?:$part)\$"] $timer
}
prove_step mbr_leaves 10m [list {assert_mailbox_request_leaves_(whole|whole_data)$}] $timer
# Only requests that software has written are sent, and a request that is
# dropped because the Link ends is reported as dropped
set on_its_way {assert_mailbox_request_(kept_here|leaves_(whole|whole_data))$}
prove_step mbr_from_box 10m [list {assert_mailbox_request_kept_here$} \
    {assert_mailbox_request_sent_only_if_software_wrote_it$} \
    {assert_mailbox_request_dropped_when_link_gone$}] \
  [concat $mine [list $on_its_way]]
prove_step mine_from_box 5m \
  [list {u_inv_mine\.\w*assert_adapter_inside_inv_local_kept$}] [list \
  {u_inv_timer\.} {assert_mailbox_request_(malformed_fails|dropped|sent_only)} \
  $on_its_way {assert_register_access_enables_back$}]
prove_step mine_hits_box 10m \
  [list {u_inv_mine\.\w*assert_adapter_inside_inv_local_hit_clean$}] \
  [concat $mine [list $on_its_way {assert_mailbox_request_(dropped|sent_only)} \
    {u_inv_timer\.assert_adapter_inside_inv_timer_waits$}]]
foreach part {full_time in_time_answered cut_no_abort timeout_below} {
  prove_step mbr_$part 10m [list "assert_mailbox_request_$part\$"] \
    [concat $timer [list {assert_mailbox_request_full_time$}]]
}
set answers {success_needs_successful_resp malformed_fails poisoned_reported_unsupported \
  success_has_data read_data abort_needs_abort_or_timeout error_header_from_refusal \
  answer_used answer_ends end_right}
inside_fact mailbox_tag_closed {u_fv.u_mailbox_request.answered_q |->
  u_fv.u_mailbox_request.tag_closed_q} \
  "@(posedge clk) disable iff (u_fv.rst_checks)"
prove_step mbr_tag_closed 10m [list {::assert_inv_mailbox_tag_closed$}] $mine
foreach part $answers {
  prove_step mbr_$part 10m [list "assert_mailbox_request_$part\$"] \
    [concat $mine [list {::assert_inv_mailbox_tag_closed$}]]
}
# Request that is being sent. The watched request is in the mailbox, on the
# path or at the pins. It is in only one of these places, with the header that
# software gave it, and it hasn't left before.
set request u_fv.u_mailbox_request
set watched "!$request.shared && !$request.watch_off"
set in_box "$box.state inside {1, 2} && $box.its_alike"
set on_path "$box.on_path &&
  $box.path_packet\[17:14\] == $box.watched_enables"
set at_pins "$box.starting &&
  $box.out_packet\[17:14\] == $box.watched_enables"
proc header_as_given {packet} {
  global box
  set equal {}
  foreach bits {4:0 21:14 55:32} {
    lappend equal "$packet\[$bits\] == $box.meant\[$bits\]"
  }
  return [join $equal { && }]
}
foreach {name text} [subst -nocommands {
  before_reset {$request.taken |-> $request.before_reset}
  not_forgotten {$request.takes |-> !$request.forgets}
  box_first {$watched && $in_box |-> !$request.left}
  path_first {$watched && $on_path |-> !$request.left}
  pins_first {$watched && $at_pins |-> !$request.left}
  box_alone {$watched && $in_box && $box.state == 1 |->
    !($on_path) && !($at_pins)}
  path_alone {$watched && $on_path |-> !($at_pins)}
  box_header {$watched && $in_box |->
    $box.its_opcode == $box.meant\[4:0\] &&
    $box.its_enables == $box.meant\[21:14\] &&
    $box.its_address == $box.meant\[55:32\]}
  pins_whole {$watched && $at_pins && $box.tx_midway |->
    !$request.starts_stopped}
}] {
  inside_fact mailbox_way_$name $text "@(posedge clk) disable iff (u_fv.rst_checks)"
}
inside_fact mailbox_way_path_header \
  "$watched && $on_path |-> [header_as_given $box.path_packet]" \
  "@(posedge clk) disable iff (u_fv.rst_checks)"
inside_fact mailbox_way_pins_header \
  "$watched && $at_pins |-> [header_as_given $box.out_packet]" \
  "@(posedge clk) disable iff (u_fv.rst_checks)"
set going_out [concat $mine [list {::assert_inv_mailbox_way_}]]
prove_step mailbox_way 15m [list {::assert_inv_mailbox_way_}] $mine
prove_step mailbox_sent 10m [list \
    {assert_mailbox_request_(only_legal_requests_sent|sent_at_most_once)$} \
    {assert_mailbox_request_(reset_no_request|header_sent_unchanged)$}] $going_out
prove_step mailbox_later 5m [list {assert_mailbox_request_starts_later$}] \
  $going_out

# Receiver closes before FDI goes down, and nothing of the previous Link
# remains when a new one comes up
set receiver [list \
    {u_fdi_receive\..*assert_fdi_receive_active_req_(falls_after_sts|low_in_reset)$} \
  {u_fdi_receive\..*assert_fdi_receive_closed_before_(down_state|state_exit)$}]
set ends {}
foreach fact {state_shown closes_first down_closed reset_closed} {
  lappend ends "u_inv_ends\\.assert_adapter_inside_inv_$fact\$"
}
lappend ends {u_fdi_receive\..*assert_fdi_receive_active_req_rises_in_allowed_state$}
foreach fact {ending disabled_pending init_starts linkreset_pending
    no_response_received} {
  lappend ends "u_inv_ends\\.assert_adapter_inside_inv_$fact\$"
}
prove_step receiver 10m $receiver {}
set early [concat [list $hears $rounds] $receiver $flags]
prove_in_turn ends 10m $ends $early
set early [concat $early $ends]
# Request of the remote counts for the round while the Link is up. FDI
# enters Active only with all four messages of its round.
lappend for_round {::assert_inv_active_got_} {u_inv\.assert_adapter_inside_inv_requested_in_round$}
set for_round [concat $for_round $ends]
prove_step active_got 10m [list {::assert_inv_active_got_}] $for_round
prove_step asked_round 15m [list {u_inv\.assert_adapter_inside_inv_requested_in_round$}] \
  $for_round
prove_step entry 20m [list \
    {u_fv\.assert_d2d_adapter_active_needs_}] $for_round

# Stall of FDI begins in Active only, so there is none in Reset, and an agreed
# state change moves FDI at once
set begins \
    {u_fdi_stall\..*assert_fdi_stall_(active_exit_after|req_(falls|low|only|rises))_}
set unstalled {u_inv_stall\.assert_(?:\w+_)?inv_(none_wanted|reset_unstalled)$}
prove_step begins 10m [list $begins] $early
prove_step unstalled 10m [list $unstalled] [concat $early [list $begins]]
lappend early $begins $unstalled
# These need the flags for going down, which are proven after the exchange
set alone [list {u_inv_ends\.assert_adapter_inside_inv_nothing_agreed$} \
  {u_state\.assert_adapter_state_down_not_alone$} \
  {u_state\.assert_adapter_state_no_linkreset_while_coming$}]
set later [concat $base [list $rounds $response $waiting $started $begins \
  $unstalled] $receiver $ends $alone $crossing]
prove_step caps 10m [list $caps] $later

# Data words. None waits inside, so an accepted word leaves in the same
# cycle or the path is shut.
set ways {u_inv_(drain|speed)\.assert_(?:\w+_)?inv_}
prove_step drain 10m [list {u_inv_drain\.assert_(?:\w+_)?inv_(down_first|drain_down)$}] \
  [list {u_inv_drain\.} {u_inv_ends\.} {u_state\.} {u_mainband\.} \
    {u_inv_link\.}]
prove_step ways 10m [list $ways] $later
lappend later $ways
set path {u_inv_(up|down)\.assert_(?:\w+_)?inv_path_}
prove_step path 10m [list $path] $later
lappend later $path
set states [list {u_state\.assert_adapter_state_(disabled_done|linkreset_done)$} \
  {u_state\.assert_adapter_state_(link_state_shown|linkerror_after_rdi)$} \
  {u_state\.assert_adapter_state_(down_shown_first|inband_stays)$}]
prove_step states 10m $states $later
set later [concat $later $states]
prove_step trdy_state 10m [list {assert_fdi_transfer_trdy_only_in_allowed_state$}] $later
lappend later {assert_fdi_transfer_trdy_only_in_allowed_state$}

# FDI is held as long as RDI may be about to leave Active
set stall {u_inv_stall\.assert_(?:\w+_)?inv_(leaves_\w+|is_stalled|left_seen|no_entry)$}
prove_step stall 10m [list $stall] $later
lappend later $stall
set words [list {assert_d2d_adapter_no_word_after_stall$} {assert_d2d_adapter_stall_clean$} \
  {u_mainband\.assert_adapter_mainband_(data_held|taken_|trdy_|valid_alone)} \
  {u_mainband\.assert_adapter_mainband_quiet_until_active$}]
prove_step words 10m $words $later
set later [concat $later $words]
prove_step new_link 10m [list {assert_adapter_state_retrain_new_link$}] $later
prove_step order 20m [list \
    {u_mainband\..*assert_word_order_}] $later
if {[llength $CLOCKS] > 1} {
  set names {}
  foreach n $crossed { lappend names "\\.assert_$n\$" }
  prove_step crossed 10m $names $later
}

# Stall on both sides. Facts that hold within a few cycles are proven first.
proc answer {names} { return "u_inv_answer\\.assert_(?:\\w+_)?inv_(?:$names)\$" }
set full [answer active_both|acked_held|full_leaves]
prove_step held_full 10m [list $full] $later
lappend later $full
set behind {u_state\.assert_adapter_state_(behind_goes_down|no_active_when_down)$}
foreach {name part} {
  owed_known rdi_known|up_after_reset|from_reset
  owed_ages age_counts|age_reached
  owed_agreed pending_agreed
  owed_retrain from_retrain
} {
  set part "u_inv_owed\\.assert_(?:\\w+_)?inv_(?:$part)\$"
  prove_step $name 10m [list $part] $later
  lappend later $part
}
prove_step no_active 10m [list {assert_adapter_state_no_active_when_down$}] $later
lappend later $behind
prove_step behind 10m [list {u_inv_stall\.assert_adapter_inside_inv_behind_over$} $behind] \
  $later
lappend later {u_inv_stall\.assert_adapter_inside_inv_behind_over$}
# FDI enters LinkError even if the Protocol Layer never acknowledges a stall.
# Only a proof without that promise counts for this rule, so no later step may
# try it.
set unanswered {assert_adapter_state_linkerror_unanswered$}
prove_small unanswered 10m [list $unanswered] $later \
  {^(?!.*assume_fdi_stall_ack_eventually$)} {}
foreach p [rules_named [list $unanswered]] {
  if {[info exists proven($p)]} { continue }
  puts "STEP unanswered leaves $p for good"
  set all_rules [lsearch -all -inline -not -exact $all_rules $p]
}
prove_step retrain 10m [list {u_inv_stall\.assert_adapter_inside_inv_retrain_seen$}] $later
lappend later {u_inv_stall\.assert_adapter_inside_inv_retrain_seen$}
prove_step stalled 10m [list {assert_adapter_state_retrain_stalled$}] $later
set lean [list {assert_fdi_stall_req_(falls_with_ack_high|low_in_reset|rises_with_ack_low)$} \
    {assert_d2d_adapter_stall_clean$}]
foreach {name part} {
  acks {assert_rdi_stall_ack_(falls_after_req_falls|low_after_reset|rises_after_req)$}
  want want_kept|want_down|want_held|want_keeps|rise_late
  both both_up|gone_stays|down_stays|no_gap
  out taken_down|opens|offered|taken_too|no_ack
  ready ready_stays|soon_shut|soon_answered
  asks held_soon|requests_soon
  goes_bound goes_soon|goes_stays
} {
  if {$name ne "acks"} { set part [answer $part] }
  prove_step $name 10m [list $part] $later
  lappend later $part
  lappend lean $part
}
# FDI stays stalled from the stall of RDI until RDI has left. The gate stays
# shut for all of that time, so no word and no `lp_irdy` is high when RDI is out
# of Active.
if {[llength $CLOCKS] > 1} {
  set both_up "u_inv_answer.rdi_up && u_inv_answer.fdi_up"
  set ending dut.linkManager.linkEnding
  crossing_fact halted_ack "!(rdi_lpStallAck && $both_up) || $ending ||
    u_inv_answer.is_stalled" $at_clk
  crossing_fact halted_active "!($both_up) || $ending || dut.bothActive" $at_clk
  inside_fact halted_ending "$ending && u_inv_answer.fdi_up |=>
    $ending || !u_inv_answer.fdi_up" \
    "@(posedge clk) disable iff (u_fv.dom_rst)"
  crossing_fact gate_shut "!dut.gateShut || $off_txGate"
  crossing_fact gate_wanted "!$side.txGate.io_desired ||
    fdi_plStateSts == 4'h1 || fdi_plStateSts == 4'h3 ||
    fdi_plStateSts == 4'hB"
  set halts {::assert_inv_(halted_(ack|active|ending)|gate_(shut|wanted))$}
  prove_step halts 5m [list $halts] $later
  lappend later $halts
  set halted {::assert_inv_halted_full$}
  prove_step halted 10m [list $halted] $later
  lappend later $halted
  set shut [list {::assert_inv_left_shut$} {::assert_inv_shut_until_active$} \
    {::assert_inv_left_off$}]
  prove_in_turn shut 5m $shut [concat $crossing [list $halted]]
  prove_step gate_rules 10m [list \
    {assert_d2d_adapter_irdy_only_active$} {assert_d2d_adapter_no_data_down$} \
    {assert_d2d_adapter_no_(irdy|valid)_in_reset$}] [concat $crossing $shut]
  set later [concat $later $shut]
  set leaves {::assert_inv_leaves_(halted|unwanted)$}
  set clk_alone 0
  prove_in_turn leaves 5m [list {::assert_inv_leaves_unwanted$} \
    {::assert_inv_leaves_halted$}] \
    [concat $crossing [list $halts $halted] $shut [list \
      {u_rdi_stall\.} {u_fdi_stall\.} {u_inv_drain\.} {u_inv_stall\.} \
      {u_state\.assert_adapter_state_(rdi|link)_state_} \
      {u_state\.assert_adapter_state_down_(exit_cause|shown_first)$} \
      {u_state\.assert_adapter_state_retrain_(after_rdi|exit_waits|new_link)$} \
      {u_inv_answer\.\w+_inv_(both_up|goes_stays|rise_late|want_\w+)$} \
      {u_inv\.\S*_inv_left_(what|when|sent)$}]]
  set clk_alone 1
  lappend later $leaves
  source [file join [file dirname [info script]] .. d2d_adapter_sep \
    drain_overlap.tcl]
}
# The rest follows from these facts and the stall rules alone
set open {dut.bothActive dut.rdiDown dut.fdiHeld dut.gateShut rdi_lpIrdy \
  rdi_lpValid rdi_lpStallAck fdi_plTrdy fdi_plStallReq fdi_plStateSts \
  dut.linkManager.io_linkmgmt_stallreq}
set stalls {{u_rdi_stall\.} {u_fdi_stall\.}
    {assume_rdi_phy_(offer_drained_during_stall|stall_released_eventually)}}
foreach {name part} {
  out_parts out_in_stall|out_in_active
  out_up out_in_up
  drains assert_fdi_stall_offer_drained_eventually$
  old_ends stale_ends|new_requested
  new_answered new_answered
  new_held new_held
  ready_comes ready_comes
  answered assert_d2d_adapter_stall_answered$
  goes {assert_(d2d_adapter_stall_released|rdi_stall_ack_released_eventually)$}
} {
  if {![string match assert_* $part]} { set part [answer $part] }
  if {$name in {new_answered answered}} {
    prove_answered $name 10m [list $part] $lean $stalls $open
  } else {
    prove_small $name 10m [list $part] $lean $stalls $open
  }
  lappend lean $part
}
# Signals of an old Link that are still high fall eventually, and a word that is
# lost until then belongs to that Link. Both follow from the handshakes and the
# facts on them. Only with one shared clock is there a fixed number of cycles
# for it.
set in_error_soon {}
if {[llength $CLOCKS] == 1} {
  set in_error_soon {{assert_adapter_inside_inv_shut_in_error$}
    {assert_adapter_state_linkerror_in_time$}}
  prove_step gate_shuts 10m $in_error_soon $later
  lappend later {*}$in_error_soon
}
prove_step sunk 10m [list {assert_adapter_mainband_(none_after_sunk|sunk_no_retrain)$} \
  {assert_adapter_inv_sunk_is_stale$}] $later
set last_steps {assert_adapter_(inside_inv_pending_|inv_behind_pending$)}
prove_step last_steps 10m [list $last_steps] $later
set lean_down [list $last_steps {assert_adapter_inv_sunk_is_stale$} \
  {*}$in_error_soon {assert_adapter_inside_inv_behind_over$} \
  {assert_fdi_stall_(active_exit_after|offer|req|state)_} \
  {assert_adapter_inside_inv_reset_unstalled$} \
  {*}$states]
set down_open {fdi_plStallReq fdi_plTrdy fdi_plStateSts fdi_plRxActiveReq \
  rdi_lpIrdy rdi_lpValid u_inv.fsm_agreed}
foreach {name part} {
  ends_shut {assert_adapter_inside_inv_ends_shut$}
  ends_asked {assert_adapter_inside_inv_ends_requested$}
  ends_acked {assert_adapter_inside_inv_ends_acked$}
  ends_both {assert_adapter_inside_inv_ends_both$}
  old_ends_up {assert_adapter_state_behind_ends$}
} {
  prove_answered $name 10m [list $part] $lean_down \
    {{u_fdi_stall\.} {assume_fdi_receive_active_sts_}} $down_open
  lappend lean_down $part
}
prove_answered lost_ends 10m [list {assert_adapter_mainband_sunk_goes_down$} \
  {assert_adapter_state_late_stall_ends$}] $lean_down \
  {{u_fdi_stall\.} {assume_fdi_receive_active_sts_}} $down_open
# LinkError ends an offered word within two cycles. With separate clocks it ends
# once the gate has followed.
set offer_ends {assert_d2d_adapter_offer_ends_in_linkerror$}
if {[llength $CLOCKS] == 1} {
  set cleaned [list {assert_adapter_inv_linkerror_cleaned$}]
  prove_step cleaned 10m $cleaned $later
  prove_small offer_ends 10m [list $offer_ends] $cleaned \
    {{assume_rdi_phy_(linkerror_|min_linkerror_cycles)}} {rdi_lpIrdy rdi_lpValid}
} else {
  prove_step offer_ends 10m [list $offer_ends] $overlap_known
}
prove_step quiet 10m [list {assert_d2d_adapter_stalled_quiet$}] [concat $later $lean]

# Message that no table defines or without a valid destination takes the Link
# down in time. The advertised local capabilities are logged, also while RDI
# goes down.
prove_step undefined 15m [list \
    {assert_d2d_adapter_(astray_cause|astray_linkerror|astray_reported|undefined_linkerror)$}] \
        $later
prove_step logged 10m [list \
    {assert_adapter_exchange_(logged_cause|logged_once|logged_right|sent_caps_logged)$}] $later

# Each local message is correct from its creation to the pins
set form [concat $base [list $filled {u_inv_form\.} {assert_adapter_inside_inv_out_steady$}]]
foreach part {made buffer put slot next out parity} {
  prove_step form_$part 5m [list "u_inv_form\\..*assert_adapter_inside_inv_form_$part\$"] $form
}
prove_step messages 5m [list \
    {u_messages\.assert_adapter_messages_}] $form
# `lp_cfg` signals of RDI against the rules that the sideband channel of the
# Physical Layer assumes. The bus checker is related to the decoder first.
set bus {u_inv_bus\.assert_(?:\w+_)?inv_bus_}
prove_step bus 10m [list $bus] $form
prove_step lp_cfg 10m [list \
    {u_lp_cfg\.g_sender\.assert_sideband_bus_}] \
  [concat $form [list $bus]]

# Block flags the NOP before a request for Active, and the request, as the
# checker does
foreach {name text} {
  nop_marked {dut.linkManager.fdiNopSeen |-> u_fv.u_state.nop_shown_q}
  nop_first {dut.linkManager.nopFirst |-> u_fv.u_state.nop_shown}
  active_marked {dut.linkManager.activeReqEdgeReg |->
    u_fv.u_state.active_cause || u_fv.u_state.fdi_moves}
} {
  assert -name assert_inv_$name \
    "@(posedge clk) disable iff (u_fv.rst_checks) $text"
  lappend all_rules <embedded>::assert_inv_$name
}
set marked_active {::assert_inv_(nop_marked|nop_first|active_marked)$}
prove_step cause_marks 5m [list $marked_active] $later
prove_step cause 10m [list {u_state\.assert_adapter_state_active_cause$}] \
  [concat $later [list $marked_active]]

# State of the capability exchange in the block against the messages on the
# ports. A message of the previous Link may still be in flight when RDI goes
# down, and has ended before the next Link can come up.
proc exchange_fact {name text} {
  global all_rules
  assert -name assert_inv_caps_$name \
    "@(posedge clk) disable iff (u_fv.rst_checks) $text"
  lappend all_rules <embedded>::assert_inv_caps_$name
}
set sm dut.linkManager.initSM
set lm dut.linkManager
set sent $sm.advCapSentPayload
set got $sm.advCapRcvdPayload
set queue_in u_inv_messages
set ports_ex u_fv.u_exchange
set ending u_inv_ends.link_ending
set phy u_fv.u_rdi_phy
set is_up u_fv.rdi_up
# Index of the local capability message among the kinds
set k 8
set new_link "$phy.inband_pres_is_new && rdi_plInbandPres"
set of_before "($ending || !$is_up &&
  (!($new_link) || rdi_plStateSts == 4'hA))"
set places "$queue_in.places\[$k\]"
set just_left "($queue_in.left_kind_1\[$k\] || $queue_in.left_kind_2\[$k\])"
set behind "($queue_in.queued\[$k\] || $queue_in.buffer_kind\[$k\] ||
  $queue_in.out_kind\[$k\])"
set silent "!fdi_plRxActiveReq && !fdi_lpRxActiveSts"
foreach {name text} [subst -nocommands {
  got {$sm.advCapRcvdFlag |-> $ports_ex.got_q}
  queued {$sm.advCapSentFlag |-> $sm.advCapQueued}
  low {$is_up && !rdi_plInbandPres |=> !rdi_plInbandPres || !$is_up}
  state {$sm.stateReg >= 3 |-> $sm.resolvedReg}
  buffer {$queue_in.buffer_kind\[$k\] |->
    $queue_in.buffer_packet\[127:64\] == $sent}
  queue {$queue_in.queued\[$k\] |->
    $queue_in.memory\[$queue_in.at_slot\[$k\]\]\[127:64\] == $sent}
  got_new {$ports_ex.got_q && !$sm.advCapRcvdFlag && !$sm.io_remoteDown |->
    \$past($ports_ex.rx_caps) &&
      $ports_ex.got_caps_q == \$past($ports_ex.rx_data) ||
    \$past($ports_ex.rx_caps, 2) &&
      $ports_ex.got_caps_q == \$past($ports_ex.rx_data, 2)}
  got_bits {$sm.advCapRcvdFlag |-> $got == $ports_ex.got_caps_q}
  ask {$sm.stateReg == 2 |-> fdi_plStateSts == 0 || $lm.lsmDown}
  ask_silent {$sm.stateReg < 3 && !$lm.lsmDown |-> $silent}
  ask_follows {($ending && fdi_plStateSts == 0 && $silent) \[*3\] |=>
    fdi_plStateSts != 0}
  ask_quiet {$ending && rdi_plStateSts == 0 |-> rdi_lpStateReq != 4'h1}
  ask_begins {$ending && !\$past($ending) |-> !$is_up}
  ask_late {$ending && $sm.stateReg < 3 && fdi_plStateSts == 0 |-> !$is_up}
  low_gone {$queue_in.low_for == '1 |-> $places == 0}
  low_count {$queue_in.low_for == '1 || $phy.inband_pres_low_cycles <= $queue_in.low_for}
  low_far {$phy.inband_pres_low_cycles > 8 |-> $queue_in.low_for == '1}
  pres_same {$phy.inband_pres_q == $queue_in.was_up}
  pres_kept {$phy.inband_pres_is_new |-> $phy.inband_pres_q}
  new_old {$phy.inband_pres_is_new |-> $places == 0 || $queue_in.false_link_q}
  new_empty {!$is_up && $new_link && rdi_plStateSts != 4'hA |-> $places == 0}
  seen_empty {$lm.fsm.rdiResetSeenReg && $lm.fsm.stateReg == 4'hA && $is_up |->
    $places == 0}
  down_stays {$lm.lsmDown && $is_up && $places != 0 |=>
    $lm.lsmDown || $ending || !$is_up}
  put_known {$sm.advCapQueued && !$lm.lsmDown |=>
    $sm.advCapQueued || $lm.lsmDown}
  rises {$places != 0 && \$past($places) == 0 |->
    $sm.advCapQueued || $lm.lsmDown || $ending}
  place {$places != 0 && !$sm.advCapQueued |->
    $lm.lsmDown && $is_up || $of_before}
  offer {$sm.io_tx_valid |-> !$sm.advCapQueued}
  offer_up {$sm.io_tx_valid |-> $is_up}
  offer_down {$sm.io_tx_valid && $lm.lsmDown |-> !\$past($lm.lsmDown)}
  offer_right {$sm.io_tx_valid |-> !$ending}
  bits_free {$sm.io_tx_valid && !$sm.advCapQueued |-> $places == 0}
  bits_out {$queue_in.out_kind\[$k\] |->
    $queue_in.out_packet\[127:64\] == $sent}
  bits_tx {$ports_ex.tx_caps |-> $ports_ex.tx_data == $sent}
  started {$queue_in.out_kind\[$k\] && $queue_in.out_beat != 0 |->
    $ports_ex.started || $of_before}
  left {$just_left |-> $ports_ex.sent || $of_before}
  flag_end {$sm.advCapSentFlag && !$is_up && !$ending |-> \$past($is_up)}
  fresh {$ports_ex.was_in_reset |-> !$ports_ex.sent && !$ports_ex.started}
  sent {$sm.advCapSentFlag && !$ports_ex.sent |-> $ending}
  sent_old {$ports_ex.sent && !$sm.advCapQueued |->
    !$is_up || $lm.lsmDown || $ending}
  sent_seen {$ports_ex.sent && $is_up && $lm.lsmDown |->
    !$lm.fsm.rdiResetSeenReg || $ending}
  sent_bits {$ports_ex.sent && $sm.advCapQueued |->
    $sent == $ports_ex.sent_caps}
  sent_way {$ports_ex.sent && $is_up && $sm.advCapQueued &&
    !$sm.advCapSentFlag && !$ending |-> $just_left}
  sent_comes {($ports_ex.sent && $is_up && $sm.advCapQueued && !$ending)
    \[*3\] |-> $sm.advCapSentFlag}
  result_sent {$sm.resolvedReg |-> $sm.advCapSentFlag && $sent\[0\] &&
    $sent\[4\] && $sent\[7\]}
  result_end {$sm.resolvedReg && !$is_up && !$ending |-> \$past($is_up)}
  result_got {$sm.resolvedReg && $is_up && !$ending |-> $sm.advCapRcvdFlag &&
    $got\[0\] && $got\[4\] && $got\[7\] && !$got\[11\] ||
      !rdi_plInbandPres || !\$past(rdi_plInbandPres)}
  result_passed {$sm.resolvedReg && $is_up && !$ending |-> $ports_ex.passed}
  result_state {$sm.resolvedReg |-> $sm.stateReg >= 2}
  invalid_state {$sm.invalidReg |-> $sm.stateReg == 2}
  one_result {!($sm.resolvedReg && $sm.invalidReg)}
  flag_empty {$sm.advCapSentFlag && $is_up && !$ending |-> !$behind}
  way_only {$ports_ex.sent && $is_up && !$ending && !$lm.lsmDown |-> !$behind}
  sent_silent {$ports_ex.sent |-> !$sm.io_tx_valid}
  sent_only {$ports_ex.sent |-> !$behind}
  held_clear {$sm.io_hold && !$sm.io_restart |->
    !$sm.advCapQueued && !$sm.resolvedReg && !$sm.invalidReg}
  queued_state {$sm.advCapQueued |-> $sm.stateReg >= 2}
  bits_known {$sm.advCapQueued |-> $sent\[4\] && $sent\[7\]}
  left_one {!($queue_in.left_kind_1\[$k\] && $queue_in.left_kind_2\[$k\])}
  log_left {$ports_ex.caps_valid |-> $just_left}
  logged_kept {$ports_ex.caps_logged |-> $ports_ex.sent}
  left_bits {$ports_ex.sent && $just_left |-> $sent == $ports_ex.sent_caps}
  left_log {$ports_ex.sent && $just_left |-> !$ports_ex.caps_logged}
}] {
  exchange_fact $name $text
  set caps_text($name) $text
}
# Four of them hold alone. The facts that look at no more than two clocks hold
# together. If they held for a few clocks they also hold in the next, from any
# state. This is one step for each fact, and then all of them from reset.
set caps_first {::assert_inv_caps_(low_count|one_result|ask_follows|ask_quiet)$}
set caps_sum {}
foreach {name text} [array get caps_text] {
  if {[regexp {\|=>|\[\*} $text]} { continue }
  if {[regexp {^(.*?)\|->(.*)$} [regsub -all {\s+} $text { }] -> if then]} {
    set text "!($if) || ($then)"
  }
  set caps_now($name) "($text)"
  lappend caps_sum "($text)"
}
set caps_all "([join $caps_sum { && }])"
foreach name [lsort [array names caps_now]] {
  set clocks 4
  if {$name in {ask_late low_far invalid_state}} { set clocks 6 }
  if {$name eq "offer_right"} { set clocks 8 }
  exchange_fact step_$name \
    "(1'b1 ##1 $caps_all \[*$clocks\]) ##1 1'b1 |-> $caps_now($name)"
}
exchange_fact together "1'b1 ##1 1'b1 |-> $caps_all"
set caps_steps {::assert_inv_caps_step_}
set caps_given [concat $base [list $rounds $filled {u_inv_form\.} \
  {assert_adapter_inside_inv_out_steady$} {u_inv_ends\.} {u_inv_messages\.} \
  {u_inv_arrival\.} {u_inv\.} {u_inv_owed\.} \
      {u_messages\.assert_adapter_messages_} \
  {u_fdi_state\.} {u_state\.} \
      {assert_adapter_exchange_} $caps_first]]
prove_step exchange_first 10m [list $caps_first] $caps_given
prove_step exchange_plain 2m [list {::assert_inv_caps_(low|put_known)$}] \
  $caps_given
prove_step exchange_step 10m [list $caps_steps] \
  [concat $caps_given [list {::assert_inv_caps_(low|put_known)$}]] {} 1
prove_step exchange_all 10m [list {::assert_inv_caps_together$}] \
  [concat $caps_given [list $caps_steps]]
prove_step exchange 10m [list {::assert_inv_caps_(?!step_)\w+$}] \
  [concat $caps_given [list $caps_steps {::assert_inv_caps_together$}]]
set aex {assert_adapter_exchange_(sent_once|inband_after|(invalid|success)_right}
append aex {|logged_\w+|result_fixed|timeout_(ends|linkerror))$}
prove_step exchange_rules 10m [list $aex] \
  [concat $caps_given [list {::assert_inv_caps_(?!step_)}]]
prove_step exchange_once 10m [list {assert_adapter_exchange_sent_once$}] [list \
  {::assert_inv_caps_(?!step_)} {u_inv\.} {u_inv_ends\.} {u_inv_link\.} \
  {u_inv_messages\.\w*assert} {u_inv_(fdi|rdi)_\d\..*_(queue_|no_)} \
  {u_inv_own\.\w*_(credit_fresh|local_reset|path_reset)$} \
  {u_inv_wait\..*_first_starts$} {u_inv_stall\.\w*_(none_wanted|reset_)} \
  {assert_adapter_exchange_(false_start|sent_caps)} {assert_fdi_receive_} \
  {assert_fdi_stall_(req|active)}]
# Three of the rules for a Retrain in the exchange have no proof yet with
# separate clocks, so they are only checked with one clock
if {[llength $CLOCKS] == 1} {
  source [file join [file dirname [info script]] exchange_through_retrain.tcl]
  prove_step exchange_success 10m \
    [list {assert_adapter_exchange_success_comes$}] \
    [concat $caps_given $through_retrain [list {::assert_inv_caps_(?!step_)} \
      {assert_adapter_exchange_(?!success_comes|timeout_comes)}]]
}

# Flags of the Responder for a request to go down, against the requests that
# the checker has counted. RDI may be down for all of that time. The first facts
# show that RDI doesn't come up while an end is still due or FDI is in
# LinkError.
proc mark_fact {name text} {
  global all_rules
  assert -name assert_inv_mark_$name \
    "@(posedge clk) disable iff (u_fv.rst_checks) $text"
  lappend all_rules <embedded>::assert_inv_mark_$name
}
set view u_fv.u_state
set res dut.linkManager.responder
foreach {name text} [subst -nocommands {
  error_quiet {fdi_plStateSts == 4'hA && rdi_plStateSts == 0 |->
    !$phy.active_req_after_nop_q}
  up_never {$ending |-> !$is_up}
  error_down {fdi_plStateSts == 4'hA |-> !$is_up}
}] { mark_fact $name $text }
set exchanged [concat $caps_given [list {::assert_inv_caps_(?!step_)}]]
prove_step mark_quiet 3m [list {::assert_inv_mark_error_quiet$}] $exchanged
prove_step mark_up 10m [list {::assert_inv_mark_(up_never|error_down)$}] \
  [concat $exchanged [list {::assert_inv_mark_error_quiet$}]]
# Responder receives the RDI state two clocks later, and each flag for the
# end of a Link takes one more. An answer is sent only with RDI up.
foreach {name text} [subst -nocommands {
  down {$res.io_linkDown == \$past($view.rdi_down, 2)}
  none {$res.io_noLink == \$past($view.no_link, 2)}
  down_q {$res.linkDownPrev == \$past($res.io_linkDown)}
  none_q {$res.noLinkPrev == \$past($res.io_noLink)}
  state {$res.io_lsmState == fdi_plStateSts}
  live_up {|$view.live |-> \$past(!$view.link_ended)}
  been_end {|$view.been_there_q |-> \$past($view.link_ended)}
  answer_up {$view.answered != 0 |->
    \$past(rdi_plStateSts inside {4'h1, 4'hB})}
  record {!(|$view.live && |$view.been_there_q)}
  known {fdi_plStateSts inside {4'h0, 4'h1, 4'h3, 4'h9, 4'hA, 4'hB, 4'hC}}
}] {
  if {![string match {*|->*} $text]} { set text "1'b1 \[*4\] |-> $text" }
  mark_fact $name $text
}
# For each of the two down states a flag has its cause in the checker. This is a
# request that is still open, one of this Link, or one whose answer was sent.
set marks {}
foreach {way i u flag} {dis 1 _1 reqDisableRcvd lrs 0 {} reqLinkResetRcvd} {
  set mark_due "($view.theirs\[$i\] || $view.has_to_go\[$i\])"
  set mark_cause "($mark_due || $view.at_state\[$i\])"
  set mark_asks "$res.rx[expr {$i ? {ReqDisable} : {ReqLinkReset}}]"
  mark_fact came_$way \
    "$mark_asks && !$res.tooLate$u |-> \$past($view.they_ask\[$i\], 2)"
  set mark_heard "$res.$flag && !$res.ended$u && !$view.live\[$i\]"
  set ended_before "\$past($view.link_ended)"
  set mark(open_$way) "(!$res.leftOpen$u || $mark_cause)"
  set mark(live_$way) "(!($res.$flag && !$res.linkOver$u &&
    !$res.followed$u) || $mark_cause || $view.live\[$i\])"
  set mark(gone_$way) "((!($mark_heard && !$mark_cause) || $ended_before) &&
    (!($mark_heard) || rdi_plStateSts inside {4'h1, 4'hB} || $view.link_ended ||
      $ended_before))"
  lappend marks $mark(open_$way) $mark(live_$way) $mark(gone_$way)
}
set marks "([join $marks { && }])"
foreach name [lsort [array names mark]] {
  mark_fact $name "1'b1 \[*2\] |-> $mark($name)"
  mark_fact step_$name "$marks \[*5\] ##1 1'b1 |-> $mark($name)"
}
mark_fact together "1'b1 ##1 $marks"
set mark_names {down|none|down_q|none_q|state|live_up|been_end|answer_up}
append mark_names {|record|known|came_dis|came_lrs}
set marks_plain "::assert_inv_mark_($mark_names)\$"
set mark_steps {::assert_inv_mark_step_(open|live|gone)_}
set for_marks [concat $base $ends [list $rounds {u_inv\.} \
  {::assert_inv_mark_(error|up)_}]]
prove_step mark_plain 5m [list $marks_plain] $for_marks
lappend for_marks $marks_plain
prove_step mark_step 5m [list $mark_steps] $for_marks {} 1
prove_step mark_all 6m [list {::assert_inv_mark_together$}] \
  [concat $for_marks [list $mark_steps]]
prove_step mark 3m [list {::assert_inv_mark_(open|live|gone)_}] \
  [concat $for_marks [list $mark_steps {::assert_inv_mark_together$}]]
# Every transition down therefore has its cause, and FDI goes there while the
# next Link comes up only for the remote
set marked [concat $exchanged $for_marks \
  [list {::assert_inv_mark_(?!step_)}]]
# Two of the flags in the block depend on the others for this, so it is again
# one step
set flag_list {}
foreach {name flag} {sent req_sent answered rsp_received answers rsp_left
    agreed agreed asked asked pending pending} {
  foreach {way i} {dis 1 lrs 0} {
    set flag_text(${name}_$way) \
      "(!u_inv_ways.$flag\[$i\] || u_inv_ways.caused\[$i\])"
    lappend flag_list $flag_text(${name}_$way)
  }
}
set flag_all "([join $flag_list { && }])"
foreach name [lsort [array names flag_text]] {
  mark_fact step_way_$name "$flag_all \[*6\] ##1 1'b1 |-> $flag_text($name)"
}
mark_fact ways_together "1'b1 ##1 $flag_all"
prove_step ways_step 5m [list {::assert_inv_mark_step_way_}] $marked {} 1
prove_step ways_all 5m [list {::assert_inv_mark_ways_together$}] \
  [concat $marked [list {::assert_inv_mark_step_way_}]]
lappend marked {::assert_inv_mark_ways_together$}
set flags_seen {u_inv_ways\..*assert_(?:\w+_)?inv_way_(?!received|goes)\w+$}
prove_step ways_each 3m [list $flags_seen] $marked
lappend marked $flags_seen
# Stall of FDI needs a cause as well. The flags for going down are proven
# first.
set rises [list {u_fdi_state\.u_sts\..*assert_rdi_state_code_defined$} \
  {u_inv_ends\.assert_(?:\w+_)?inv_(disabled|linkreset)_pending$} {u_inv_stall\.}]
set causes {}
foreach fact {live_is_remote marks_caused requests_caused leaving_pending
    trigger_caused next_caused wanted_pending} {
  lappend causes "u_inv_cause\\.assert_adapter_inside_inv_$fact\$"
}
prove_in_turn stall_cause 5m $causes [concat $marked $rises]
prove_step stall_has_cause 5m [list {assert_adapter_state_stall_has_cause$}] \
  [concat $marked $rises $causes]
prove_step ways_rules 5m [list {assert_adapter_state_(disabled_cause|linkreset_cause)$} \
  {u_state\.assert_adapter_state_down_not_alone$} \
  {u_inv_ends\.assert_(?:\w+_)?inv_(nothing_agreed|no_response_left)$}] $marked
set lately [concat $exchanged [list {u_inv_form\.} {u_inv_own\.} \
  {u_inv_tags\.} {u_inv_link\.} {u_inv_round\.} {u_inv_stall\.}]]
prove_step ways_no_response 10m \
  [list {u_inv_ends\.assert_adapter_inside_inv_no_response_left$}] $lately
prove_step ways_wake 10m \
  [list {u_fdi_wake\..*g_dut_resp\.assert_req_ack_ack_eventually$}] [list \
  {u_fdi_clock\.} {u_fdi_wake\..*_ack_} {u_inv\.\w*_(arrived|receives)_} \
  {u_inv_ends\.}]
prove_step ways_inband 10m [list {assert_adapter_state_inband_gone$}] [list \
  {::assert_inv_caps_(?!step_)} {u_fv\.assert_d2d_adapter_} {u_state\.} \
  {u_inv\.} {u_inv_ends\.} {u_inv_link\.} {u_inv_messages\.} \
  {u_inv_(fdi|rdi)_\d\..*_(queue|no)_} {::assert_inv_mark_(?!step_)}]
# Link reset of the register isn't a cause for LinkReset. The flags are
# therefore proven again with only the request of the Protocol Layer as the
# local cause.
set still_down "(u_inv_cause.theirs\[0\] || u_inv_cause.has_to_go\[0\] ||
  u_inv_cause.to_show\[0\] || u_inv_cause.at_state\[0\] ||
  u_inv_cause.rdi_in_error || u_inv_cause.error_waits)"
foreach {name text} [subst -nocommands {
  asked {dut.linkManager.fdiReqLinkReset |->
    $view.linkreset_wanted || u_inv.fdi_down[0]}
  marks {u_inv_cause.marks[0] |-> $view.linkreset_wanted || $still_down}
  visit {u_inv_cause.marks[0] |-> $view.layer_asks[0] || $still_down}
}] { mark_fact layer_$name $text }
set by_layer [concat $marked $rises $causes]
prove_step layer_marks 5m [list {::assert_inv_mark_layer_}] $by_layer
prove_step layer_rules 5m \
  [list {assert_adapter_state_linkreset_(again_not_by_register|not_by_register)$}] \
  [concat $by_layer [list {::assert_inv_mark_layer_}]]
# Request of the old Link that arrives in Reset has moved FDI before the next
# Link comes up
foreach {name text} [subst -nocommands {
  late {$view.they_ask\[0\] && fdi_plStateSts == 0 && rdi_plStateSts == 0 &&
    !rdi_plInbandPres && !rdi_plPhyInRecenter ##1 1'b1 \[*10\] |->
    fdi_plStateSts != 4'h9 || $view.our_linkreset || !u_fv.link_there}
  coming {$view.link_coming \[*3\] |-> u_inv_ends.next_state != 4'h9}
}] { mark_fact $name $text }
prove_step mark_late 6m [list {::assert_inv_mark_late$}] $marked
prove_step mark_coming 6m [list {::assert_inv_mark_coming$}] $marked
prove_step ways_alone 10m \
  [list {u_state\.assert_adapter_state_no_linkreset_while_coming$}] $marked

# Completions for the local requests. The sums of the queues are proven
# first, one step of them from any state, then the balance of the port and the
# block.
set sums_stay {u_inv_returns\..*assert_(?:\w+_)?inv_(adds|rest|ends|total)_stays?$}
set sums {u_inv_returns\..*assert_adapter_inside_inv_sums_right$}
set known {u_inv_returns\.assert_adapter_inside_inv_returns_known$}
set old {u_inv_returns\.assert_adapter_inside_inv_(fresh_clean|stale_gone)$}
set balance {u_inv_returns\.assert_(?:\w+_)?inv_(balance|early)$}
prove_step sums_stay 10m [list $sums_stay] {} {} 1
prove_step sums 5m [list $sums] [list $sums_stay]
lappend dry $sums
prove_step known 5m [list $known] $dry
lappend dry $known
set own {u_inv_own\.assert_adapter_inside_inv_(credit|own|path|one_local)_}
# Committed request has left at most four cycles later
assert -name assert_inv_start_age {@(posedge clk) disable iff (u_fv.rst_checks)
  u_inv_own.starting |-> $past(u_inv_own.commits_mine) ||
    $past(u_inv_own.commits_mine, 2) || $past(u_inv_own.commits_mine, 3) ||
    $past(u_inv_own.commits_mine, 4)}
lappend all_rules <embedded>::assert_inv_start_age
set start_age {::assert_inv_start_age$}
prove_step start_age 5m [list $start_age] [list .]
set on_own [concat $dry [list $start_age]]
prove_step own_first 5m [list \
    {u_inv_own\.assert_adapter_inside_inv_(one_local_request_queued|own_away)} \
  {u_inv_own\.assert_(?:\w+_)?inv_path_(waits|known|reset)$} \
  {u_inv_own\.assert_(?:\w+_)?inv_credit_(taken|there|fresh)$}] $on_own
# Request uses a credit, a completion or a message doesn't. In each of the
# other cases the count stays the same for a different reason.
set own_view u_inv_own
set own_full "(4'($own_view.with_returns) > 4 ? 4'd4 :
  4'($own_view.with_returns))"
foreach {name text} [subst -nocommands {
  spends_ours {$own_view.commits && !$own_view.commit_packet\[4\] |->
    $own_view.commits_mine}
  spends_idle {!$own_view.commits && !$own_view.new_epoch |=>
    4'($own_view.block_credits) == \$past($own_full)}
  spends_other {$own_view.commits && $own_view.commit_packet\[4\] &&
    !$own_view.new_epoch |=>
    4'($own_view.block_credits) == \$past($own_full)}
}] {
  assert -name assert_inv_$name \
    "@(posedge clk) disable iff (u_fv.rst_checks) $text"
  lappend all_rules <embedded>::assert_inv_$name
  prove_step $name 3m [list "::assert_inv_$name\$"] [list .]
}
prove_step own_kept 5m [list {u_inv_own\.assert_adapter_inside_inv_credit_kept$}] \
  [concat $on_own [list {::assert_inv_spends_}]]
prove_step own 10m [list $own] [concat $on_own [list $own]]
lappend dry $own
prove_step old_step 5m [list {u_inv_returns\.assert_adapter_inside_inv_stale_step$}] $dry {} 1
prove_step old_leaves 5m [list {u_inv_returns\.assert_adapter_inside_inv_stale_leaves$}] \
  [concat $dry [list {u_inv_returns\.assert_adapter_inside_inv_stale_step$}]]
lappend dry {u_inv_returns\.assert_adapter_inside_inv_stale_leaves$}
prove_step old_short 10m [list {u_inv_returns\.assert_adapter_inside_inv_stale_short$}] $dry
lappend dry {u_inv_returns\.assert_adapter_inside_inv_stale_short$}
prove_step old 20m [list $old] [concat $dry [list $known]]
prove_step balance 20m [list $balance] [concat $dry [list $known $old]]
set below {u_inv_own\.assert_adapter_inside_inv_block_credits_below_pin_credits$}
prove_step below 10m [list $below] [concat $dry [list $known $old $balance]]
prove_step old_only_new 10m [list {assert_old_requests_only_new$}] [list \
  {u_inv\.} {u_inv_own\.} {u_inv_received\.} {u_inv_remote\.} \
  {u_inv_returns\.\w*_(few_queued|shared_flows)$} {::assert_inv_remote_stays$} \
  {u_inv_(fdi_|rdi_|up_|shared)\w*\..*_(queue_known|no_credits)$} \
  {u_inv_rdi_\d\..*_(no_link_messages|queue_pays)$}]
prove_step rqc 10m [list {u_our_requests\..*assert_request_credits_open_requests_within_credits$}] \
  [concat $dry [list $known $old $balance $below]]

# How a Link that is down starts again. The count and the flags of the block are
# proven first.
foreach part {wants age served saw held no_stall stall_idle stall_time
    sideband exchange ready requests} {
  prove_step exit_$part 5m [list "u_inv_exit\\.assert_adapter_inside_inv_exit_$part\$"] \
    [list .]
}
# With separate clocks the Rx handshake of FDI ends in a counted time, whether
# the receive clock runs or is stopped. The number of activity pulses that are
# needed first depends only on the request, the gate and the two clocks. The
# rest is counting with the facts of the earlier steps.
if {[llength $CLOCKS] > 1} {
  proc rxe {names} {
    return "u_inv_rx_ends\\.assert_rx_ends_inv_receive_end_([join $names |])\$"
  }
  set watch dut.d2dMainband.rxClockWatch
  set gate dut.d2dMainband.rxGate
  set asks dut.linkManager.rxActive
  set small [list $watch.parkedReg $watch.quiet $asks.io_enable \
    $asks.io_stateAllowsAssert]
  set none [list $watch.change $watch.quiet $watch.parkedReg $gate.parked \
    $gate.active $asks.closingReg $asks.reqReg]
  prove_step rxe_first 5m [list [rxe {holds wanted quiet counts}]] {}
  prove_step rxe_stays 5m [list [rxe stays]] {}
  prove_step rxe_stands 5m [list [rxe stands]] [list \
    [rxe {holds wanted quiet}]]
  # This holds for any number of gate changes, so the gate inputs are left
  # undriven
  prove_step rxe_answer 10m [list [rxe answer]] {} [concat $small \
    $gate.io_want_0 $gate.parked]
  prove_step rxe_signs 5m [list [rxe {open shut moves}]] [list \
    [rxe {holds wanted answer}]] $small
  prove_step rxe_signs_all 5m [list [rxe signs]] [list \
    [rxe {holds wanted answer open shut moves}]] $small
  prove_small rxe_budget 5m [list [rxe budget]] [list [rxe signs]] {} $none
  prove_small rxe_age 15m [list [rxe age]] [list \
    [rxe {quiet counts stands signs}]] {} $none
  prove_small rxe_ends 5m [list [rxe ends]] [list \
    [rxe {age budget quiet stands signs}]] {} $none
  set below [rxe ends]
  foreach p [lsort -dictionary [rules_named [list \
      {u_inv_rx_ends\..*assert_rx_ends_inv_receive_end_turns$}]]] {
    regexp {g_bit\[(\d+)\]} $p -> bit
    set turns "g_bit\\\[$bit\\\]\\.assert_rx_ends_inv_receive_end_turns\$"
    prove_small rxe_turns_$bit 5m [list $turns] [list $below [rxe ends]] {} \
      $none
    set below $turns
  }
  prove_small rxe_over 5m [list [rxe over]] [list $below [rxe ends]] {} $none
  prove_step rxe_closes 5m [list [rxe {closes gone}]] [list [rxe holds]]
  # Protocol Layer holds its answer as long as the request is high
  prove_small rx_ends 10m [list {assert_adapter_state_start_rx_ends$}] [list \
    [rxe {closes stays holds gone over}]] \
        {{assume_fdi_receive_active_sts_}} \
    [concat $none u_fv.u_state.start_given]
  # Error on RDI and its path. The clock watch and the enables of the request
  # are left undriven here as well.
  proc rcw {names} {
    return "u_inv_receive_way\\.assert_receive_way_inv_receive_way_([join $names |])\$"
  }
  prove_step rcw_one_move 10m [list [rcw one_move]] {} $small
  prove_step rcw_shut 10m [list [rcw shut]] [list [rcw one_move] \
    [rxe {holds answer}]] $small
  prove_step rcw_between 10m [list [rcw between]] [list \
    [rcw {one_move shut}] [rxe {holds answer}]] $small
  prove_step rcw_wanted 5m [list [rcw wanted]] {}
  prove_step rcw_through 5m [list [rcw through]] {}
  prove_step rcw_owed 5m [list [rcw pending]] [list \
    [rcw {shut through}] [rxe holds]] $small
  prove_step error_shown 15m [list {assert_adapter_mainband_error_shown_on_clk$}] [list \
    [rcw {shut through pending}] [rxe {holds over}]]
} else {
  prove_step error_shown 10m [list {assert_adapter_mainband_error_shown_on_clk$}] {}
}
foreach part {start_held_back_ends start_passed_on start_rx_ends
    start_rx_stays_shut linkerror_exit_passed_on} {
  prove_step leaves_$part 10m [list "assert_adapter_state_$part\$"] [list .]
}

# Each transition of FDI down has a cause, and FDI in Active stands for a
# complete round
set in_ways [concat $base [list $rounds $response {u_inv_ends\.} \
  {u_inv\..*assert_adapter_inside_inv_(left_sent|received_left|resp_sent_requested)$} \
  {u_inv\..*assert_adapter_inside_inv_resp_left_sent$} \
  {u_inv_ways\.} {assert_adapter_state_link_state_shown$}]]
prove_step ways_goes 5m [list {u_inv_ways\..*assert_adapter_inside_inv_way_goes$}] \
  [concat $in_ways $marked]
set in_round [concat $in_ways $later [list \
    {assert_d2d_adapter_active_needs_} \
  {u_inv_round\.}]]
foreach part {crossed word received unmoved undone requested req_there resp_there
    may} {
  prove_step round_$part 5m [list "u_inv_round\\.assert_adapter_inside_inv_round_$part\$"] \
    $in_round
}
prove_step active_words 5m [list {assert_d2d_adapter_no_early_data$}] \
  [list {u_inv_round\.}]
set gate_open_facts $later
if {[llength $CLOCKS] > 1} { lappend gate_open_facts {*}$overlap_known }
prove_step words_only_active 10m \
  [list {assert_d2d_adapter_words_only_active$}] \
  [concat $gate_open_facts [list {u_inv_round\.}]]

# Due answer to the remote is in one place of the block and is counted there
foreach part {received out waits} {
  prove_step owed_$part 5m \
    [list "u_inv_answers\\..*assert_adapter_inside_inv_answer_$part\$"] \
    [concat $base [list $rounds {u_inv_answers\.} {u_inv_arrival\.}]]
}
prove_step owed_rules 5m [list {assert_adapter_handshake_answer_(known|requested)$}] \
  [list {u_inv_answers\.} {u_inv_messages\.}]

# Error on its path to a register, to the Protocol Layer and to LinkError.
# The block needs a few clocks for each, and the rules follow from that alone.
set times [list {u_inv\.} {u_inv_arrival\.} {u_inv_times\.} {u_inv_exit\.}]
foreach part {shown falls fatal wire none arrives message real waits rx_parity
    fdi_parity parity_real parity_waits requested soon} {
  prove_step times_$part 5m [list "u_inv_times\\..*assert_adapter_inside_inv_time_$part\$"] \
    $times
}
# Both events have a few sources inside
set events [list $ports $taken $received $held $queued $sources $next \
  $fdi_puts $fdi_queues $rdi_puts $rdi_queues {u_inv_arrival\.}]
foreach part {refused fdi_refused undefined never parity fdi_parity} {
  prove_step event_$part 5m [list "u_inv_events\\.assert_adapter_inside_inv_event_$part\$"] \
    $events
}
# Switch drops a message for another destination. It takes each message from
# its queue, which never holds more than one of them, and that one arrived at
# the pins one or two clocks before. The tool doesn't finish with all bits of
# the header at once, so each byte is a separate fact.
set returns u_inv_returns
set switch $channel.switch
set msg_count "{$returns.queue_in\[0\] == $returns.queue_out\[0\] &&
  $returns.maybe_full\[0\],
  5'($returns.queue_in\[0\] - $returns.queue_out\[0\])}"
set msg_first "$returns.held\[0\]\[$returns.queue_out\[0\]\]"
set shows_msg "$rdi_node.io_rxOut_valid &&
  $rdi_node.io_rxOut_bits\[4:0\] inside {5'h12, 5'h1b}"
set in_error "(rdi_lpLinkError || rdi_plStateSts == 4'hA)"
foreach {name text} [subst -nocommands {
  msg_one {$msg_count <= 1}
  msg_room {$returns.puts\[0\] |-> $msg_count == 0 || $returns.takes\[0\]}
  msg_waits {$msg_count != 0 && !$returns.takes\[0\] |=> $returns.takes\[0\]}
  msg_since {$msg_count != 0 |-> \$past($returns.puts\[0\]) ||
    \$past($returns.puts\[0\], 2) && !\$past($returns.takes\[0\])}
  msg_source {$returns.puts\[0\] |-> $rdi_node.io_rxArrived_valid &&
    $returns.put_packet == $rdi_node.io_rxArrived_bits}
  msg_out {$shows_msg |-> $msg_count != 0 &&
    $rdi_node.io_rxOut_bits\[63:0\] == $msg_first\[63:0\]}
  msg_out_takes {$shows_msg && $rdi_node.io_rxOut_ready |->
    $returns.takes\[0\]}
  msg_astray {$shows_msg && $switch.lowerMalformed |->
    \$past(u_fv.rx_astray, 2)}
  shown_arrives {$rdi_node.io_rxArrived_valid |->
    \$past(u_fv.rx_done && !u_fv.rx_parity_error) &&
    $rdi_node.io_rxArrived_bits == \$past(u_fv.rx_packet)}
  shown_apart {$rdi_node.io_rxArrived_valid |=>
    !$rdi_node.io_rxArrived_valid}
  shown_others {$rdi_node.io_rxOut_valid && !($shows_msg) |->
    !$switch.lowerMalformed}
  shown_switched {$switch.io_err_invalidRouteLower |->
    $rdi_node.io_rxOut_valid && $switch.lowerMalformed}
  shown_ready {$shows_msg && $switch.lowerMalformed |->
    $rdi_node.io_rxOut_ready}
  shown_once {$shows_msg && !$rdi_node.io_rxOut_ready |=>
    $rdi_node.io_rxOut_ready}
  comes_undefined {u_fv.rx_undefined |-> ##\[1:3\]
    regs_sideband_invalidRoute}
  comes_odd {u_fv.rx_odd |-> ##\[1:3\] regs_sideband_invalidRoute}
  comes_astray {u_fv.rx_astray |-> ##\[1:3\] regs_sideband_invalidRoute}
  comes_bad {u_fv.rx_astray || u_fv.rx_undefined || u_fv.rx_odd |-> ##\[1:3\]
    regs_sideband_invalidRoute}
  comes_fdi {u_fv.u_fdi_config.req_opcode_unknown |-> ##\[1:3\]
    regs_sideband_invalidRoute}
  comes_parity {u_fv.rx_done && u_fv.rx_parity_error |-> ##\[1:3\]
    (regs_sideband_invalidRoute || regs_sideband_parityErrEvent)}
}] {
  assert -name assert_inv_$name \
    "@(posedge clk) disable iff (u_fv.dom_rst) $text"
  lappend all_rules <embedded>::assert_inv_$name
}
foreach {name text} [subst -nocommands {
  asked_route {regs_sideband_invalidRoute |-> ##\[0:2\]
    (dut.internalLinkErrorRequest || $in_error)}
  asked_parity {regs_sideband_parityErrEvent |-> ##\[0:2\]
    (dut.internalLinkErrorRequest || $in_error)}
  asked_there {dut.internalLinkErrorRequest |-> ##\[0:3\]
    $in_error}
  asked_down {regs_linkDownError |-> ##\[0:3\] $in_error}
  asked_other {u_fv.u_errors.fatal_now &&
    !(rdi_plTrainError && !u_fv.u_errors.linkerror_q) |-> ##\[0:12\]
    $in_error}
}] {
  assert -name assert_inv_$name \
    "@(posedge clk) disable iff (u_fv.rst_checks) $text"
  lappend all_rules <embedded>::assert_inv_$name
}
for {set byte 0} {$byte < 8} {incr byte} {
  set byte_bits "\[[expr {8 * $byte + 7}]:[expr {8 * $byte}]\]"
  # In the first clock after a reset there is no earlier word to compare with
  assert -name assert_inv_msg_new_$byte "@(posedge clk) disable iff
    (u_fv.rst_checks) \$past($returns.puts\[0\]) |->
      $msg_first$byte_bits == \$past($returns.put_packet$byte_bits)"
  assert -name assert_inv_msg_old_$byte "@(posedge clk) disable iff
    (u_fv.dom_rst) $msg_count != 0 && !\$past($returns.puts\[0\]) |->
      $msg_first$byte_bits == \$past($returns.put_packet$byte_bits, 2)"
  lappend all_rules <embedded>::assert_inv_msg_new_$byte \
    <embedded>::assert_inv_msg_old_$byte
}
foreach name {asked_route asked_parity asked_there asked_down comes_fdi
    comes_parity} {
  prove_step $name 3m [list "::assert_inv_$name\$"] \
    [concat $events $times [list {u_inv_events\.}]]
}
foreach name {shown_switched shown_arrives shown_others shown_apart
    shown_ready shown_once comes_odd comes_undefined} {
  prove_step $name 3m [list "::assert_inv_$name\$"] [list .]
}
prove_step msg_count 3m \
  [list {::assert_inv_msg_(one|room|waits|since|source)$}] [list .]
prove_step msg_new 3m [list {::assert_inv_msg_new_}] [list .]
prove_step msg_old 3m [list {::assert_inv_msg_old_}] [list .]
prove_step msg_out 3m [list {::assert_inv_msg_out}] [list .]
set message_way [list {::assert_inv_(msg|shown|comes)_}]
prove_step msg_astray 3m [list {::assert_inv_msg_astray$}] $message_way
prove_step event_dropped 5m [list {u_inv_events\.assert_adapter_inside_inv_event_dropped$}] \
  $message_way
prove_step comes_bad 3m [list {::assert_inv_comes_(astray|bad)$}] [list .]
prove_step times_late 5m [list {u_inv_times\.assert_adapter_inside_inv_time_late$}] \
  [list {::assert_inv_(comes|asked)_} \
    {assert_adapter_inside_inv_time_(fdi_parity|requested|soon)$}]
foreach part {held wanted} {
  prove_step times_$part 5m [list "u_inv_times\\..*assert_adapter_inside_inv_time_$part\$"] \
    [concat $times [list {::assert_inv_(comes|asked)_}]]
}
prove_step error_astray 5m [list {assert_d2d_adapter_astray_cause$}] \
  [concat $message_way [list {u_inv_events\.}]]
prove_step error_real 5m [list {assert_(?:\w+_)?inv_time_parity_(real|waits)$} \
  {g_kind\[0\]\.assert_adapter_errors_reported_real$}] [list {u_inv_events\.}]
# Bad packet is reported in its own clock, not only eventually, and so is each
# error wire
prove_step parity_exact 5m \
  [list {u_errors\.assert_adapter_errors_parity_(each_shown|none_added)$}] \
  [list {assert_(?:\w+_)?inv_time_(rx_parity|fdi_parity|parity_real)$}]
prove_step wire_exact 5m [list {assert_adapter_errors_wire_exact$}] \
  [list {assert_(?:\w+_)?inv_time_(wire|none)$}]
# Count of the block is never behind that of the checker, so the timeout of
# a stall occurs in the block first
prove_step stall_counted 5m [list {u_inv_stall\.assert_adapter_inside_inv_stall_counted$}] {}
prove_step stall_timeout 5m [list {assert_adapter_errors_stall_timeout_answered$}] \
  [list {u_inv_stall\.assert_adapter_inside_inv_stall_counted$}]
# In Raw Format there are no registers between RDI and FDI
set same_edge {}
if {[llength $CLOCKS] > 1} {
  set on_rx "@(posedge rx_clk) disable iff (u_fv.rx_rst_checks)"
  set gate dut.d2dMainband.rxGate.active
  inside_fact edge_open \
    "$gate |-> fdi_plRxActiveReq && fdi_lpRxActiveSts" $on_rx
  inside_fact edge_comes "rdi_plValid && $gate |-> fdi_plValid &&
    fdi_plData == rdi_plData && fdi_plError == rdi_plError" $on_rx
  inside_fact edge_goes {fdi_plValid |-> rdi_plValid &&
    fdi_plData == rdi_plData && fdi_plError == rdi_plError} $on_rx
  inside_fact edge_reset_phy {u_fv.u_rdi_phy.rx_rst_q == u_fv.rx_rst_q}
  inside_fact edge_reset_rdi {u_fv.u_rdi_reset.rx_rst_q == u_fv.rx_rst_q}
  prove_step edge_resets 5m [list {::assert_inv_edge_reset_}] \
    [list {assert_adapter_inside_inv_error_none_at_start$}]
  prove_step edge_ways 5m [list {::assert_inv_edge_(open|comes|goes)$}] \
    [list {u_inv_receive_way\.assert_receive_way_inv_receive_way_(one_move|pending|shut|through)$} \
      {u_inv_rx_ends\.assert_rx_ends_inv_receive_end_(answer|closes|gone|holds)$}]
  lappend same_edge {::assert_inv_edge_} \
    {u_inv_receive_way\.assert_receive_way_inv_receive_way_(between|wanted)$} \
    {u_inv_receive_way\.assert_receive_way_inv_receive_way_(pending|through)$} \
    {assert_fdi_receive_(data_low_in_reset|stream_id|stream_id_in_reset|tied_stream_id_stable)$} \
    {assert_adapter_mainband_(data_held|error_shown_on_clk|offer_is_remote)$} \
    {u_transmit\.assert_word_order_bypassed_word_unchanged$}
}
prove_step same_edge 5m [list {assert_adapter_mainband_(error_same_edge|receive_same_edge)$} \
  {u_receive_path_end\.assert_receive_path_all_goes_up$}] $same_edge
# Each rule then needs one or two of these facts and nothing of the block
set seen_errors {u_fv.u_errors.came u_fv.u_errors.reported}
foreach kind {1 2 3} {
  prove_small error_message_$kind 5m \
    [list "g_kind\\\[$kind\\\]\\..*assert_adapter_errors_event_eventually_reported\$"] \
    [list "g_message\\\[$kind\\\]\\.assert_(?:\\w+_)?inv_time_"] {} $seen_errors
}
prove_small error_parity 5m [list {g_parity\.assert_adapter_errors_event_eventually_reported$}] \
  [list {assert_(?:\w+_)?inv_time_(rx|fdi)_parity$}] {} {regs_sideband_parityErrEvent
    u_fv.rx_done u_fv.rx_packet u_fv.u_fdi_config.req_has_bad_parity}
prove_small error_wire 5m [list \
    {g_kind\[[456]\]\..*assert_adapter_errors_}] \
  [list {assert_(?:\w+_)?inv_time_(wire|none)$}] {} $seen_errors
prove_small errors_shown 5m [list \
    {u_errors\..*assert_adapter_errors_(shown_falls|upstream_error_eventually_shown)$}] \
  [list {assert_(?:\w+_)?inv_time_(shown|falls|fatal)$}] {} \
  {u_fv.u_errors.up_in u_fv.u_errors.up_out}
# All causes but one reach LinkError in time. After `pl_trainerror` the Physical
# Layer itself enters LinkError.
prove_step error_other 5m [list {::assert_inv_asked_other$}] \
  [list {(assert_adapter_inside_inv_time_(late|requested|soon)|assert_inv_asked_down)$}]
prove_small error_to_rdi 5m [list {assert_adapter_errors_fatal_to_rdi$}] \
  [list {::assert_inv_asked_other$}] {{assume_rdi_phy_trainerror_leads_to_linkerror$}} \
  {rdi_lpLinkError u_fv.u_errors.fatal_now}
prove_step error_rules 5m [list {u_errors\.}] [list {u_inv_times\.}]
# Damaged header takes the Link down for any assumed length of its packet. The
# length is therefore undriven here, and these steps use only facts that were
# proven the same way.
set open_length u_fv.u_rx.data_follows
prove_step sure_place 5m [list {assert_(?:\w+_)?inv_sure_(word|opcode|held|rest)$}] {} \
  $open_length
prove_step sure_told 5m [list {assert_adapter_inside_inv_sure_(notified|shown)$}] \
  [list {assert_(?:\w+_)?inv_sure_(word|opcode|held|rest)$}] $open_length
prove_step damaged 5m [list {assert_d2d_adapter_damaged_linkerror$}] \
  [list {assert_(?:\w+_)?inv_sure_}] $open_length
# Timer of the exchange against the age that the checker counts. Its three
# results stay high until RDI leaves Active or the Adapter itself goes down.
set ex_timer "25'($sm.paramTimer)"
foreach clocks {2 3 4 5 6 7} {
  exchange_fact timer_stall_$clocks \
    "$ports_ex.stall_ago\[$clocks\] |-> $ex_timer <= 25'd$clocks"
}
exchange_fact timer_behind \
  "$ex_timer <= $ports_ex.age || $ports_ex.age == '1"
set in_link "$ports_ex.rdi_active |->"
set kept [subst -nocommands {
  ($ports_ex.invalid_seen && $in_link $sm.invalidReg || $sm.io_goesDown) and
  ($ports_ex.finished && $in_link $sm.resolvedReg || $sm.io_goesDown) and
  ($ports_ex.timed_out && $in_link $ports_ex.rdi_linkerror ||
    $sm.io_goesDown || \$past($ports_ex.exchange_timeout))
}]
exchange_fact timer_kept $kept
set for_timer [list {u_inv\.} {u_inv_link\.} {u_inv_times\.} \
  {assert_adapter_exchange_(false_start_\w+|invalid_once|logged_once|sent_caps_logged)$} \
  {assert_adapter_exchange_(result_fixed|sent_once|timeout_ends|timeout_linkerror)$}]
prove_step exchange_timer_stall 3m \
  [list {::assert_inv_caps_timer_stall_\d$}] $for_timer
prove_step exchange_timer 3m [list {::assert_inv_caps_timer_behind$}] \
  [concat $for_timer [list {::assert_inv_caps_timer_stall_}]]
prove_step exchange_timer_kept 10m [list {::assert_inv_caps_timer_kept$}] \
  [concat $for_timer [list {::assert_inv_caps_timer_(stall|behind)}]]
prove_step exchange_not_early 3m [list {assert_adapter_exchange_timeout_not_early$}] \
  [concat $for_timer [list {::assert_inv_caps_timer_}]]
prove_step exchange_open 3m \
  [list {assert_adapter_exchange_(no_timeout_after|timeout_open)$}] \
  [concat $for_timer [list {::assert_inv_caps_timer_} \
    {assert_adapter_exchange_timeout_not_early$}]]

# Level that the Protocol Layer has to receive doesn't change again before the
# handshake for its clocks is complete. The facts on each level and on the two
# requests show it.
prove_step clock_levels 10m [list {assert_fdi_clock_req_level_}] [list \
  {assert_d2d_adapter_clk_req_} {assert_fdi_clock_req_} {u_fdi_clock\.} \
  {assert_fdi_link_info_} {assert_fdi_receive_} \
  {assert_adapter_mainband_error_} {u_mainband\.u_receive\.} \
  {assert_adapter_state_(inband|rdi_state|recenter)_} \
  {u_inv_up\.assert_adapter_inside_inv_path_}]

# Parts of a packet follow each other on RDI without a gap
prove_step port_no_gap 5m [list {assert_config_port_no_gap$}] $tags
# Place of each message, from its request until it has left. Each fact
# depends on the ones before.
set count_facts {
  {next_kind|out_kind} {ending_quiet|ending_unasked|kept_ending}
  {place|start_inside} start_known {none_starts|none_waits} no_stale
  one_kind up_from_new no_power requested not_left down_stays down_empty
  still_sent flags one_request down_no_caps caps_queued one_caps own
  new_answer sent_queued resolved_sent new_pending going_down down_restarted
  new_own enough sent_started
}
set for_counts [list {u_inv\.} {u_inv_agreed\.} {u_inv_answers\.} {u_inv_ends\.} \
  {u_inv_error_marks\.} {u_inv_link\..*_(started|waiting)_new$} \
  {u_inv_messages\.} {u_inv_speed\.} {u_inv_wait\..*_(first_starts|pending_where)$} \
  {u_inv_rdi_\d\..*_(put|queue|no)_}]
set number 0
foreach fact $count_facts {
  set rule "u_inv_count\\.assert_message_count_inv_count_($fact)\$"
  prove_step count_[incr number] 5m [list $rule] $for_counts
  lappend for_counts $rule
}
prove_step count_rise 5m \
  [list {u_inv_count\.assert_message_count_inv_count_rise_empty$}] \
  [concat $for_counts [list {u_inv_wait\.}]]
# Message starts only if one is pending. In the count of the messages each one
# is in one place from the request until it has left.
prove_step message_pending 5m \
  [list {assert_message_pause_message_starts_only_if_pending$}] [list \
  {u_inv_count\.} {u_inv_link\.g_kind\[\d+\]\.\w*_(started|waiting)_new$}]

# Request for L1 or L2 gets Active.PMNAK no sooner than the spec allows. From
# its arrival to the answer it is in one place at a time, and the remaining wait
# plus the elapsed time make up the whole wait.
set hand u_fv.u_handshake
set answerer dut.linkManager.responder
set gone_now "(!$hand.inband_pres || $hand.link_down)"
set gone "($gone_now || \$past($gone_now))"
set heard "u_inv_answers.asked\[1\]\[1\], u_inv_answers.asked\[2\]\[1\]"
set answer_queued "u_inv_messages.not_out\[11\]"
set answer_out "u_inv_messages.out_kind\[11\]"
foreach {name text} [subst -nocommands {
  heard {|{$heard} |->
    $hand.power_owed || $gone || \$past($gone_now, 2)}
  marked {$answerer.pmReqArrived |->
    u_inv_answers.asked\[2\]\[1\] || \$past(!$hand.inband_pres, 2)}
  waits {$answerer.pmReqPending |-> $hand.power_owed || $gone}
  queued {$answer_queued |-> $hand.power_owed || $gone}
  out {$answer_out |-> $hand.power_owed || $gone || \$past($gone_now, 2)}
  one_place {!$gone |-> \$onehot0({$heard, $answerer.pmReqPending,
    $answer_queued, $answer_out})}
  is_open {$hand.power_owed |-> $hand.link_down || \$past($hand.link_down) ||
    u_fv.u_remote.request_open && u_fv.u_remote.request_answer == 8'h02}
  due {$answerer.pmNakDue |-> $answerer.pmFloorLeft == 0 || $gone}
  whole_wait {$answerer.pmReqPending && !$answerer.pmNakDue &&
    $hand.power_owed && $hand.pm_steady && $hand.pm_in_active &&
    $hand.fdi_req_active && !$gone |->
    7'($hand.pm_age) + 7'($answerer.pmFloorLeft) >= 7'd16}
}] {
  inside_fact power_$name $text "@(posedge clk) disable iff (u_fv.rst_checks)"
}
set for_power [list {u_inv\.} {u_inv_link\.} {u_inv_messages\.} \
  {u_inv_received\.} {u_inv_answers\.} {u_fv\.u_messages\.} \
  {assert_adapter_handshake_(answer_known|link_gone|one_request)} \
  {assert_adapter_state_(link|no_power)}]
prove_step power_waits 15m [list {::assert_inv_power_}] $for_power
prove_step pmnak_floor 10m [list {assert_adapter_handshake_pmnak_floor$}] \
  [concat $for_power [list {::assert_inv_power_}]]

# Many of the remaining rules follow within a few clocks from all facts
# together, also where the few facts of a step aren't enough. Facts that depend
# on a strict form are used only in the second pass, so that a rule doesn't
# depend on one without need. A round that adds nothing is the last of its pass.
proc prove_from_all {name with_promised {forms {}}} {
  global all_rules proven promised near_first
  set near_first 0
  for {set round 1} {$round <= 4} {incr round} {
    task -set <embedded>
    set facts {}
    foreach p [array names proven] {
      if {[get_property_info $p -list liveness]} { continue }
      if {$with_promised || ![info exists promised($p)]} { lappend facts $p }
    }
    set open {}
    foreach p $all_rules {
      if {[info exists proven($p)]} { continue }
      if {[get_property_info $p -list liveness]} { continue }
      if {[llength $forms] || ![llength [strict_for $p]]} { lappend open $p }
    }
    if {![llength $open]} { break }
    set minutes [expr {2 + [llength $open] / 200}]
    prove_rules [free_name ${name}_$round] ${minutes}m $open $facts \
      [assumes_with $forms] {} 0
    if {![llength [proven_of $open]]} { break }
  }
  set near_first 1
}
prove_from_all from_all_plain 0
prove_from_all from_all_promised 1
# Each group of rules is tried with no facts first, then with the few that are
# related to it
proc prove_group {name time wanted given} {
  global proven
  set round 0
  foreach facts [list {} $given] {
    incr round
    set open 0
    foreach p [rules_named $wanted] {
      if {![info exists proven($p)]} { incr open }
    }
    if {!$open} { return }
    prove_step ${name}_$round $time $wanted $facts
  }
}
set other_checkers {adapter_mainband adapter_progress fdi_clock_req fdi_link_info
  fdi_receive fdi_stall fdi_state fdi_transfer message_pause rdi_state_req
  req_ack word_order}
foreach {name wanted given} [list \
  moves {u_state\.assert_adapter_state_} [concat $later [list {u_inv_ways\.}]] \
  active {u_fv\.assert_d2d_adapter_} [concat $later [list {u_inv_round\.}]] \
  errors {u_errors\.assert_adapter_errors_} [list {u_inv_exit\.}] \
  answers {u_handshake\..*assert_adapter_handshake_} [concat $base [list $rounds]] \
  capabilities {u_exchange\.assert_adapter_exchange_} \
    [concat $later [list {::assert_inv_caps_}]] \
  accesses {assert_register_access_} $dry \
  requests {assert_(old_requests|remote_requests|request_credits)_} $dry \
  completions {assert_(config_port|fdi_config)_} $dry \
  mailbox {assert_mailbox_request_} $mine \
  others "assert_((?:[join $other_checkers |])_|adapter_inside_inv_credit_comes\$)" \
    $later] {
  prove_group group_$name 10m [list $wanted] $given
}

prove_from_all from_groups_plain 0
prove_from_all from_groups_promised 1

# Rules against a Link that stays down, a hang or lost data come first
set critical {adapter_state_answers_inband adapter_state_start_comes \
  rdi_state_req_nop_before_new_req_in_reset \
  rdi_state_req_nop_within_limit_in_reset \
  adapter_exchange_caps_eventually_sent \
  adapter_exchange_sent_once adapter_exchange_success_comes adapter_exchange_success_right \
    adapter_exchange_invalid_right \
  adapter_exchange_inband_after adapter_exchange_result_shown_on_fdi \
    adapter_progress_reaches_active adapter_handshake_active_requested \
  adapter_handshake_one_request adapter_handshake_no_active_timeout_down \
  adapter_handshake_no_active_timeout_after_answer adapter_handshake_active_answered \
  adapter_handshake_power_answered adapter_handshake_power_answered_in_retrain \
    adapter_handshake_down_answered \
  d2d_adapter_active_needs_local_response \
  d2d_adapter_active_needs_remote_response d2d_adapter_active_needs_local_request \
  d2d_adapter_active_needs_remote_request d2d_adapter_words_only_active \
    rdi_state_req_nop_before_active_req_in_retrain \
  adapter_state_retrain_exit_requested adapter_state_retrain_new_link d2d_adapter_stall_answered \
    fdi_stall_offer_drained_eventually \
  rdi_stall_ack_released_eventually fdi_receive_active_req_falls_after_sts req_ack_ack_eventually \
    adapter_state_retrain_follows \
  adapter_state_retrain_stalled adapter_state_behind_goes_down adapter_state_no_active_when_down \
  adapter_state_higher_in_time adapter_state_higher_way adapter_state_behind_ends \
  adapter_state_late_stall_ends adapter_mainband_none_after_sunk adapter_mainband_sunk_no_retrain \
  adapter_mainband_sunk_goes_down \
  adapter_state_linkerror_follows adapter_errors_fatal_to_rdi \
  adapter_errors_linkerror_cause adapter_errors_linkerror_held adapter_handshake_answer_requested \
    adapter_handshake_pmnak_deadline \
  adapter_handshake_timeout_not_early adapter_handshake_timeout_comes_on_link \
    adapter_handshake_timeout_state \
  adapter_handshake_active_timeout_comes adapter_handshake_active_timeout_not_early \
  adapter_exchange_no_timeout_after adapter_exchange_timeout_comes_on_link \
    adapter_exchange_timeout_not_early \
  adapter_exchange_lost_link_no_pass d2d_adapter_lost_link_no_active \
  adapter_state_linkreset_reached adapter_state_disabled_reached adapter_state_disabled_not_lost \
  adapter_state_remote_linkreset_reached adapter_state_remote_disabled_reached \
  adapter_state_answer_followed word_order_no_unrequested_word word_order_words_in_order \
  word_order_accepted_word_offered_eventually rdi_tx_offer_held_until_accepted \
    adapter_mainband_data_held adapter_mainband_waits_on_fdi \
  word_order_word_count_no_overflow \
  d2d_adapter_no_early_data fdi_receive_data_only_while_open d2d_adapter_stalled_quiet \
    fdi_receive_closed_before_state_exit \
  adapter_state_linkreset_cause adapter_state_disabled_cause adapter_mainband_taken_offered \
    adapter_mainband_taken_flushed \
  adapter_mainband_quiet_until_active \
  adapter_mainband_trdy_before_release adapter_mainband_trdy_before_move \
    adapter_mainband_trdy_stays_down \
  adapter_handshake_unsent_timeout_comes d2d_adapter_speed_shown fdi_config_completion_eventually \
    fdi_config_completion_only_for_pending_req \
  register_access_eventually_answered register_access_reaches_regs_once \
    remote_requests_eventually_answered remote_requests_answer_requested \
    mailbox_request_ends_in_time \
  mailbox_request_full_time mailbox_request_answer_ends mailbox_request_answer_used \
    mailbox_request_tag_unique \
  mailbox_request_goes_out adapter_inside_inv_credit_fresh d2d_adapter_sends_known \
    config_port_credit_used_and_returned config_port_no_gap \
  adapter_inside_inv_credit_comes message_credit_returned_within_limit request_credits_all_back \
    request_credits_open_requests_within_credits \
  request_credits_none_extra d2d_adapter_astray_reported d2d_adapter_astray_linkerror \
  d2d_adapter_undefined_linkerror adapter_exchange_sent_caps_logged adapter_exchange_logged_cause}
set names $in_error_soon
foreach name $critical { lappend names "assert_$name\$" }
set at_last 1
prove_step critical 180m $names [list .]

# All other rules, with all of these facts available
prove_step rest 180m [list .] [list .]

# Rules that are still open are tried with all strict forms. A proof from
# here holds only for the PHY in this repository.
set at_last 0
prove_from_all from_all_strict 1 $strict_forms

# Some covers take more clocks than one search reaches. They are searched in
# pieces, each from the end of the one before. The extra assumptions only make a
# search shorter, so a cover that is reached is real.
#
# With several clocks the pieces may let them tick together, in a separate task.
# This only finds a path to the covers. The pieces have no result of their own,
# and the covers themselves are searched from there with free clocks. In a long
# walk some inputs are also held quiet, and no reset occurs after the first
# piece. These rules apply to the walk alone. The later pieces continue after it
# with free clocks.
proc cover_in_pieces {name time covers quiet ways {ticks free} {resting {}}
    {later {}}} {
  global result_task CLOCKS
  task -set <embedded>
  set name [free_name $name]
  set goals {}
  foreach cover $covers {
    set found {}
    foreach p [get_property_list -include {type cover}] {
      if {[regexp $cover $p]} { lappend found $p }
    }
    if {[llength $found] != 1} { error "$name needs one cover, not $found" }
    lappend goals [lindex $found 0]
  }
  task -create $name -source_task <embedded> -copy_assumes -copy_stopats \
    -copy $goals
  task -set $name
  set at "@(posedge clk) disable iff (u_fv.dom_rst)"
  foreach text $quiet { assume "$at $text" }
  set together [expr {$ticks eq "together" && [llength $CLOCKS] > 1}]
  set engines [expr {$together ? "-engine_mode {Ht N B AM}" : ""}]
  set walk $name
  if {$together} {
    set walk [free_name ${name}_walk]
    task -create $walk -source_task $name -copy_assumes -copy_stopats
    task -set $walk
    foreach clock [lrange $CLOCKS 1 end] {
      assume "$clock == [lindex $CLOCKS 0]"
    }
    foreach text $resting { assume "$at $text" }
  }
  set from {}
  set piece 0
  set last_together [expr {$together ? [llength $ways] : 0}]
  foreach text [concat $ways $later] {
    # New rule drops the traces of its task, so this one gets a new task
    if {$piece == 1 && $together && [llength $resting]} {
      set begun $walk
      set walk [free_name ${name}_no_reset]
      task -create $walk -source_task $begun -copy_assumes -copy_stopats
      task -set $walk
      assume "!u_fv.dom_rst"
    }
    if {$piece == [llength $ways]} {
      set walk $name
      task -set $walk
    }
    set limit [expr {$piece < $last_together ? $time : [time_for $time]}]
    set p ${walk}::way_$piece
    incr piece
    cover -name $p "$at $text"
    prove -property $p {*}$from -time_limit $limit {*}$engines
    set status [get_status $p]
    if {$status ne "covered"} { break }
    set from [go_on_from $p]
  }
  if {$status ne "covered"} { set goals {} }
  # Cover that isn't reached this way is left to the search below
  foreach goal $goals {
    set p [regsub {^[^:]*::} $goal ${name}::]
    prove -property $p {*}$from -time_limit [time_for $time] {*}$engines
    set status [get_status $p]
    if {$status eq "covered"} { set result_task($goal) $name }
    puts "STEP $name ends with $p $status"
  }
  if {![llength $goals]} { puts "STEP $name ends with $p $status" }
  task -set <embedded>
}
# Inputs after the last edge of a trace are checked only at the next edge,
# and the tool may have chosen some that break an assumption there. They are
# left out.
proc go_on_from {p} {
  global CLOCKS
  set kept [expr {[get_property_info $p -list trace_length] -
    ([llength $CLOCKS] > 1 ? 2 : 1)}]
  return [list -from $p -cycle [expr {max($kept, 1)}]]
}
# Answer is sent without a Link and without a credit, once all 32 are used
set up "u_fv.rdi_active && rdi_plInbandPres"
set spent {}
set apart [expr {[llength $CLOCKS] > 1 ? 1 : 2}]
for {set i $apart} {$i <= 32} {incr i $apart} {
  lappend spent "$up && u_fv.tx_credits_out == $i"
}
lappend spent "$up && u_fv.tx_no_credit && u_inv_remote.contexts != '0" \
  "$up && u_fv.tx_no_credit && u_inv_remote.completions != '0"
cover_in_pieces no_credit 20m {cover_d2d_adapter_answer_without_credit$} \
  {{!rdi_plCfgCrd} {!rdi_plTrainError && !fdi_lpLinkError &&
    !regs_linkDownError && !regs_internalFatalError}} $spent together \
  {{!rdi_plStallReq && !rdi_plValid && !fdi_lpValid && !fdi_lpIrdy}
    {!rdi_plError && !rdi_plCError && !rdi_plNfError}
    {!regs_linkReset && !regs_swRetrain && rdi_plStateSts inside {4'h0, 4'h1}}}
# Timeout of an answer with no other activity. The path goes through the
# exchange, the handshake for Active and the local request that stays open. The
# inputs are quiet until the Adapter itself requests LinkError. No piece ends
# within a packet, as a packet that turns out bad has no continuation from
# there.
set exchange u_fv.u_exchange
set handshake u_fv.u_handshake
set requester dut.linkManager.requester
set quiet_until "\$past(rdi_lpLinkError)"
set calm_but_stall [join {
  !regs_linkReset !regs_swRetrain !regs_internalFatalError !regs_linkDownError
  !fdi_lpLinkError !fdi_lpValid !fdi_lpCfgVld !rdi_plValid
  !rdi_plError !rdi_plCError !rdi_plNfError !rdi_plTrainError
  !regs_mailboxSideband_req_valid !regs_sidebandRegTarget_resp_valid
} " && "]
set calm_inputs "$calm_but_stall && !rdi_plStallReq"
set linked "rdi_plStateSts == 4'h1 && rdi_plInbandPres &&
  !rdi_plPhyInRecenter && !rdi_plCfgVld"
set asking "$linked && fdi_plStateSts == 4'h0 && rdi_lpStateReq == 4'h1 &&
  $handshake.active_asked"
set waiting "$asking && $handshake.open_q"
foreach {name code message} {linkreset 4'h9 LinkReset disabled 4'hC Disable} {
  set asks "$linked && fdi_plStateSts == 4'h1 && fdi_lpStateReq == $code"
  set out "$asks && $requester.leftReq$message && $handshake.open_q"
  set ways [list "$linked" "$linked && $exchange.agrees" \
    "$linked && $exchange.exchange_success && fdi_plInbandPres" \
    "$asking && u_inv_messages.not_out\[0\]" "$asking && $handshake.tx_req" \
    "$waiting" \
    "$waiting && $handshake.active_owed" \
    "$waiting && $handshake.active_owed && fdi_plRxActiveReq &&
      fdi_lpRxActiveSts" \
    "$waiting && $handshake.tx_rsp_active" \
    "$linked && fdi_plStateSts == 4'h1 && fdi_lpStateReq == 4'h1" \
    "$asks" "$asks && $requester.sentReq$message" "$out"]
  foreach clocks {16 32 48 60} {
    lappend ways "$out && $requester.requestTimer == 24'd$clocks"
  }
  cover_in_pieces ${name}_times_out 5m "cover_adapter_state_${name}_by_timeout\$" [list \
    {regs_timeoutCycles == 24'd64 && !u_fv.settled} \
    "$quiet_until || $calm_inputs" \
    "$quiet_until || u_fv.u_state.timed_out || !u_fv.u_errors.fatal_now &&
      !u_fv.u_errors.may_be_fatal" \
    "fdi_plStateSts != 4'h0 || u_fv.u_state.they_ask == '0 &&
      fdi_lpStateReq inside {4'h0, 4'h1} &&
      rdi_plStateSts inside {4'h0, 4'h1}" \
    "$quiet_until || !(fdi_plStateSts inside {4'h1, 4'h3}) ||
      $linked && fdi_lpStateReq inside {4'h1, $code}" \
    "##1 $quiet_until || \$past(fdi_lpStateReq) != $code ||
      fdi_lpStateReq == $code"] $ways together
}
# The remote requests parity in a Retrain, and the local refusal is sent there.
# The path up is the one from above, with the timeouts off, as a short one would
# end the exchange. RDI stalls before Retrain, and no packet arrives there,
# which keeps the search short.
set told "$linked && fdi_plStateSts == 4'h1 && !u_fv.u_remote.untold"
set mainband dut.d2dMainband
set walk_gate $mainband.txGate.io_out
set walk_halted "$told && rdi_plStallReq && fdi_plStallReq && fdi_lpStallAck"
set in_retrain "rdi_plStateSts == 4'hB && rdi_plInbandPres && !rdi_plCfgVld &&
  !u_fv.u_remote.untold"
cover_in_pieces parity_in_retrain 20m {cover_remote_messages_parity_in_retrain$
    cover_adapter_handshake_parity_refused_in_retrain$} [list \
  {regs_timeoutCycles == 24'd0 && !u_fv.settled} \
  "$calm_but_stall && u_fv.u_state.they_ask == '0 &&
    fdi_lpStateReq inside {4'h0, 4'h1}" \
  "fdi_plStateSts != 4'h0 || !rdi_plStallReq &&
    rdi_plStateSts inside {4'h0, 4'h1}" \
  {fdi_plStateSts != 4'h1 || rdi_plStateSts == 4'hB || !rdi_plCfgVld} \
  {!u_fv.u_errors.fatal_now && !u_fv.u_errors.may_be_fatal}] \
  [concat [lrange $ways 0 9] \
    [list "$told" "$told && $walk_gate" "$told && rdi_plStallReq" "$walk_halted" \
      "$walk_halted && !$walk_gate" "$walk_halted && dut.gateShut" \
      "$walk_halted && $mainband.io_state_txAskShut && dut.gateShut" \
      "$walk_halted && rdi_lpStallAck" \
      "$in_retrain && fdi_plStateSts inside {4'h1, 4'hB}"]] together
# Receive clock stops while its side of the gate is still open, and then
# stays stopped until the watch counts it as parked. FDI is still in Reset when
# RDI leaves for LinkReset or Disabled, with the handshake for its receive side
# open.
if {[llength $CLOCKS] > 1} {
  set walk_gate dut.d2dMainband.rxGate
  set is_late dut.d2dMainband.rxDevice_late
  set rests "!$walk_gate.active && u_clocks.rx_ran_open && u_clocks.rx_left_open &&
    !u_clocks.rx_ran"
  set walk_later [list "$linked && fdi_plStateSts == 4'h0 && $walk_gate.active &&
      $is_late && fdi_plRxActiveReq && fdi_lpRxActiveSts &&
      fdi_lpStateReq == 4'h1" \
    "u_clocks.rx_left_open" \
    "u_clocks.rx_left_open && u_clocks.rx_ran && !$walk_gate.active && $is_late" \
    "$rests"]
  for {set still 4} {$still <= 32} {incr still 4} {
    lappend walk_later "$rests && u_clocks.rx_still == $still"
  }
  # In steps of four up to the limit of the watch, which depends on the ratio.
  # The clock stays parked, as an edge of it restarts the watch.
  for {set left 56} {$left >= 0} {incr left -4} {
    lappend walk_later "$rests && u_clocks.rx_still == 32 &&
      32'd$left + dut.d2dMainband.rxClockWatch.quiet >= u_inv_rx_ends.QUIET"
  }
  cover_in_pieces rx_parked 5m {cover_adapter_clocks_rx_ends_parked$} [list \
    {regs_timeoutCycles == 24'd0 && !u_fv.settled} \
    "$calm_but_stall && fdi_lpStateReq inside {4'h0, 4'h1} &&
      rdi_plStateSts inside {4'h0, 4'h1, 4'h9, 4'hC}"] \
    [lrange $ways 0 8] together [list "!rdi_plStallReq &&
      u_fv.u_state.they_ask == '0 && rdi_plStateSts inside {4'h0, 4'h1}"] \
    $walk_later
}
task -set <embedded>
prove -property [get_property_list -include {type cover}] -time_limit 60m
foreach kind [array names alive] {
  if {$alive($kind) eq "dead"} { error "no task of kind $kind reaches a packet" }
}
puts "STEP the script is through, [llength $renamed] tasks were renamed:\
  $renamed"
