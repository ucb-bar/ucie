# Shows that no value that was never written reaches a register or an output, on
# two copies of the design whose registers may start with different values. Both
# copies have the same inputs, except for data that the block may not rely on.
#
# Proof has three parts:
#   base  a clock edge in reset makes a register equal in both copies, from any
#         two states
#   step  if all registers are equal, they are equal a step later
#   out   if all registers are equal, each output is equal
#
# Some registers have no reset. Such a register, or an entry of a queue, is
# equal only while it holds valid data. The files in the target's folder give
# the conditions:
#   two_copies_when.txt   a pattern for registers, or for out.PORT, and the
#                         condition on copy a, where \1 is the group of the
#                         pattern
#   two_copies_apart.txt  registers that may always differ
#   two_copies_inputs.txt a pattern for inputs, and the condition under which
#                         both copies have the same value
#   two_copies_given.txt  facts for the first step, each with the rule that
#                         proves it
#   two_copies_wires.txt  wires that are equal whenever the registers are.
#                         They are proven first and then used in the steps,
#                         where a register combines many bits
#
# First two files only weaken what is assumed for a register, so a wrong
# line there fails a step or an output and hides nothing. The same applies to
# the inputs. An input that isn't listed is always equal in both copies, so if
# its driver shows out.PORT only under a condition, the input has to be listed
# with that condition. A wrong fact in two_copies_given.txt can hide a failure.

set verif_root $env(VERIF_ROOT)
set elab_dir $env(VERIF_ELAB)
set target_dir [file dirname [lindex \
  [exec find $verif_root/formal -path "*/$env(VERIF_TARGET)/sva.f"] 0]]
set limit 15m
if {[info exists env(VERIF_COPIES_LIMIT)]} {
  set limit $env(VERIF_COPIES_LIMIT)
}

# Lines of a file without its comments
proc lines_of {path} {
  if {![file exists $path]} { return {} }
  set file_handle [open $path]
  set text [read $file_handle]
  close $file_handle
  set lines {}
  foreach line [split $text "\n"] {
    set line [string trim $line]
    if {$line ne "" && ![string match "#*" $line]} { lappend lines $line }
  }
  return $lines
}

source $elab_dir/target.tcl
set files {}
foreach file_name [lines_of $elab_dir/rtl/filelist.f] { lappend files $elab_dir/rtl/$file_name }
analyze -sv12 $elab_dir/verif_cfg_pkg.sv
analyze -sv12 {*}$files TwoCopies.sv
set elab_args {}
if {[file exists $target_dir/elab_args.txt]} {
  set elab_args [lindex [lines_of $target_dir/elab_args.txt] 0]
}
elaborate -top TwoCopies {*}$elab_args
clock -none
reset -none
set_proofgrid_max_jobs $env(JG_JOBS)

set whens {}
foreach line [lines_of $target_dir/two_copies_when.txt] {
  regexp {^(\S+)\s+(.*)$} $line - pattern condition
  lappend whens $pattern $condition
}
# Condition under which a register or an output holds valid data, empty for
# always
proc when_of {name} {
  global whens
  foreach {pattern condition} $whens {
    set groups [regexp -inline "^${pattern}\$" $name]
    if {[llength $groups]} {
      for {set group_index 1} {$group_index < [llength $groups]} {incr group_index} {
        set condition [string map [list "\\$group_index" [lindex $groups $group_index]] $condition]
      }
      return $condition
    }
  }
  return ""
}
array set apart {}
foreach name [lines_of $target_dir/two_copies_apart.txt] { set apart($name) 1 }

# Registers of the design without the name of the copy, and the depth of
# each queue
array set seen {}
array set depth_of {}
set registers {}
foreach flop [get_design_info -list flop latch -silent] {
  if {[regexp {^a\.(.*)\.ram_ext\.Memory\[(\d+)\]} $flop - queue index]} {
    if {![info exists depth_of($queue)] || $index >= $depth_of($queue)} {
      set depth_of($queue) [expr {$index + 1}]
    }
    continue
  }
  set flop [regsub {\[[0-9:]*\]$} $flop {}]
  if {[string match a.* $flop] && ![info exists seen($flop)]} {
    set seen($flop) 1
    lappend registers [string range $flop 2 end]
  }
}

assume -bound 1 -name first_now {first}
assume -name first_once {##1 !first}
set low {}
foreach c $CLOCKS { lappend low "!$c" }
set in_reset [join $RESETS { && }]
set reset_edge "first && $in_reset && [join $low { && }] ##1\
  $in_reset && [join $CLOCKS { && }]"
set rule_count 0
proc same {name rule} {
  global rule_count name_of reset_edge
  assert -name base_$rule_count "$reset_edge |-> ##1 ($rule)"
  assume -bound 1 -name same_$rule_count $rule
  assert -name step_$rule_count "first |-> ##1 ($rule)"
  set name_of($rule_count) $name
  incr rule_count
}
# Queue between two clocks. Its entries have no reset and hold valid data from
# the read pointer up to the write pointer. Each side receives the pointer of
# the other a few edges late, so a step requires that no copy of a pointer is
# ahead of the pointer itself. This is proven like the rest, by the reset and a
# step, and nothing is assumed about it.
proc facts_of_crossing {queue depth bits} {
  set source a.$queue.source
  set sink a.$queue.sink
  # Each bit of a pointer crosses in a chain of three flops, in Gray code
  set chain {{path stage} {
    upvar bits bits
    set gray {}
    set sum {}
    for {set bit [expr {$bits - 1}]} {$bit >= 0} {incr bit -1} {
      set of [expr {$bit ? "_$bit" : ""}]
      lappend gray $path.output_chain$of.sync_$stage
      lappend sum "^{[join $gray ,]}"
    }
    return "{[join $sum ,]}"
  }}
  set write_pointer $source.widx_widx_bin
  set read_pointer $sink.ridx_ridx_bin
  set facts [list \
    "$source.widx_gray == ($write_pointer ^ ($write_pointer >> 1))" \
    "$sink.ridx_gray == ($read_pointer ^ ($read_pointer >> 1))"]
  # Pointers in order from the read pointer to the write pointer. Each is at
  # or before the next, and all lie within the depth of the queue.
  set there [list $read_pointer]
  set back {}
  foreach stage {0 1 2} {
    lappend there [apply $chain $sink.widx_widx_gray $stage]
    lappend back [apply $chain $source.ridx_ridx_gray $stage]
  }
  lappend there $write_pointer
  lappend back $read_pointer
  foreach low [lrange $there 1 end-1] high [lrange $there 2 end] {
    lappend facts "${bits}'($low - $read_pointer) <= ${bits}'($high - $read_pointer)"
  }
  foreach low [lrange $back 0 end-1] high [lrange $back 1 end] {
    lappend facts "${bits}'($write_pointer - $high) <= ${bits}'($write_pointer - $low)"
  }
  lappend facts "${bits}'($write_pointer - [lindex $back 0]) <= ${bits}'d$depth" \
    "!$sink.valid_reg || [lindex $there 1] != $read_pointer" \
    "!$source.ready_reg ||\
      ${bits}'($write_pointer - [lindex $back 0]) < ${bits}'d$depth" \
    "$source.sink_ready || $write_pointer == '0 && !$source.ready_reg" \
    "$sink.source_ready || $read_pointer == '0 && !$sink.valid_reg"
  return $facts
}
array set crossing {}
foreach register $registers {
  if {[regexp {^(.*)\.source\.mem_(\d+)(_\w+)?$} $register - queue index] &&
      (![info exists crossing($queue)] || $index >= $crossing($queue))} {
    set crossing($queue) [expr {$index + 1}]
  }
}
foreach queue [array names crossing] {
  # Pointer has one bit more than an entry number
  set depth $crossing($queue)
  set bits 1
  while {(1 << $bits) < $depth * 2} { incr bits }
  set name [string map {. \\. \[ \\\[ \] \\\]} $queue]
  set write_pointer a.$queue.source.widx_widx_bin
  set read_pointer a.$queue.sink.ridx_ridx_bin
  set low [expr {$bits - 1}]
  # Entries are also numbered in Gray code, from the pointer without its top
  # bit
  for {set place 0} {$place < $depth} {incr place} {
    set number [expr {$place ^ ($place >> 1)}]
    lappend whens "$name\\.source\\.mem_${number}(_\\w+)?" \
      "${bits}'(${low}'(${low}'d$place - ${low}'($read_pointer))) < ${bits}'($write_pointer - \
      $read_pointer)"
  }
  lappend whens "$name\\.sink\\.io_deq_bits_deq_bits_reg\\.cdc_reg" \
    "a.$queue.sink.valid_reg"
  # The two sides leave reset one after the other and then stay up. Each of
  # these chains of three flops gets the output of the previous one.
  foreach side {source sink} other {sink source} {
    foreach chain [list $side.${side}_valid_0 $side.${side}_valid_1 \
        $other.${side}_extend $other.${side}_valid] {
      set flop a.$queue.$chain.io_out_source_valid_0.output_chain.sync
      set from [expr {$chain eq "$side.${side}_valid_0" ? "1'b1" : $before}]
      same "$queue.$chain up" \
        "${flop}_0 <= ${flop}_1 && ${flop}_1 <= ${flop}_2 && ${flop}_2 <= $from"
      set before ${flop}_0
    }
  }
  set index 0
  foreach fact [facts_of_crossing $queue $depth $bits] {
    same "$queue order $index" $fact
    incr index
  }
  puts "COPIES crossing $queue, $depth places"
}
set whole 0
foreach register $registers {
  if {[info exists apart($register)]} continue
  set when [when_of $register]
  if {$when eq ""} { incr whole }
  same $register [expr {$when eq "" ? "" : "!($when) || "}]a.$register==b.$register
}
puts "COPIES [llength $registers] registers, $whole the same in every step,\
  [array size apart] may differ"
# Entries of a queue from the oldest to the newest
foreach queue [array names depth_of] {
  set bits 0
  while {(1 << $bits) < $depth_of($queue)} { incr bits }
  for {set index 0} {$index < $depth_of($queue)} {incr index} {
    if {$bits == 0} { set used "a.$queue.maybe_full" } else {
      set place "${bits}'(${bits}'d$index - a.$queue.deq_ptr_value)"
      set count "${bits}'(a.$queue.enq_ptr_value - a.$queue.deq_ptr_value)"
      set used "($count == '0 ? a.$queue.maybe_full : $place < $count)"
    }
    set word ram_ext.Memory\[$index\]
    same "$queue $index" "!$used || a.$queue.$word == b.$queue.$word"
  }
}
set shared {}
foreach line [lines_of TwoCopies.sv.ports] {
  regexp {^(\S+) (\S+) (\S+) ?(.*)$} $line - way width port same
  if {$way eq "input"} {
    if {$same eq ""} { lappend shared $port } else {
      assume -name input_$port "!($same) || a_$port == b_$port"
      puts "COPIES input $port the same when $same"
    }
    continue
  }
  set when [when_of out.$port]
  if {$when ne ""} { puts "COPIES output $port the same when $when" }
  assert -name out_$port "first |->\
    [expr {$when eq "" ? "" : "!($when) || "}]a_$port == b_$port"
}
puts "COPIES inputs always the same: $shared"
set index 0
foreach fact [lines_of $target_dir/two_copies_given.txt] {
  assume -bound 1 -name same_given_$index $fact
  puts "COPIES given $fact"
  incr index
}

proc named {type pattern} {
  return [lsearch -all -inline -regexp \
    [get_property_list -include [list type $type]] $pattern]
}
set bases [named assert {base_\d+$}]
set steps [named assert {(step_\d+|out_\w+)$}]
set start [named assume {same_(given_)?\d+$}]

set file_handle [open copies.txt w]
proc report {properties} {
  global file_handle name_of
  foreach property $properties {
    regsub {^.*::} $property {} name
    if {[regexp {^(base|step)_(\d+)$} $name - kind index]} {
      set name "$kind $name_of($index)"
    } elseif {[string match wire_* $name]} {
      set name "wire $name_of($name)"
    }
    puts $file_handle "[get_status $property] $name"
  }
}
# Each property is decided after two cycles. Engine Ht handles many of them
# together, while the other engines take one at a time and run out of time on a
# large design. All engines then run on the properties that Ht leaves open. Each
# background proof uses a processor, so at most as many start as there are jobs.
proc prove_all {properties} {
  global limit env
  set batch_size [expr {max(20, [llength $properties] / (4 * $env(JG_JOBS)))}]
  set running 0
  for {set first_index 0} {$first_index < [llength $properties]} {incr first_index $batch_size} {
    prove -property [lrange $properties $first_index [expr {$first_index + $batch_size - 1}]] \
      -engine_mode {Ht} -time_limit $limit -bg
    if {[incr running] % $env(JG_JOBS) == 0} { prove -wait }
  }
  prove -wait
  set left {}
  foreach property $properties {
    if {[get_status $property] ni {proven cex}} { lappend left $property }
  }
  puts "COPIES [llength $left] of [llength $properties] left to all engines"
  if {[llength $left]} { prove -property $left -time_limit $limit }
}
# Reset part is proven from any two states, so the start conditions of the
# steps are off here. Its counterexamples no longer apply once these are enabled
# again.
assume -disable $start
prove_all $bases
report $bases
assume -enable $start
set wire_names {}
foreach wire [lines_of $target_dir/two_copies_wires.txt] {
  set name wire_[llength $wire_names]
  assert -name $name "first |-> a.$wire == b.$wire"
  set name_of($name) $wire
  lappend wire_names <embedded>::$name
}
if {[llength $wire_names]} {
  prove_all $wire_names
  report $wire_names
  foreach property $wire_names {
    if {[get_status $property] eq "proven"} { assume -from_assert $property }
  }
}
prove_all $steps
report $steps
close $file_handle
exit -force
