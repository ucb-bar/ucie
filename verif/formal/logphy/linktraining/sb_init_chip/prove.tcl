# Sends the SBINIT pattern for the chip's own millisecond. The facts about the
# counter are proven first, because the rest depends on them.
set facts [get_property_list -include {type assert name *u_inv.*}]
prove -property $facts -time_limit 5m

# Only three rules depend on time. The others are proven with a counter that has
# any value in any cycle, so nothing but the end of a millisecond can depend on
# the counter.
set timed [get_property_list -include \
  {type assert name {*assert_sb_init_search_o* \
  *assert_sb_init_low_whole_off_period}}]
if {[llength $timed] != 3} { error "expected three rules on the time" }
set others {}
foreach p [get_property_list -include {type assert}] {
  if {$p ni $facts && $p ni $timed} { lappend others $p }
}
set given [get_property_list -include {type assume}]
task -create any_count -source_task <embedded> -copy_stopats \
  -copy [concat $others $given]
stopat -task any_count dut.requester.sendPatternCounter
prove -task any_count -time_limit 10m
foreach p $others { set result_task($p) any_count }

# No run can wait for a whole millisecond, so what follows one is shown from a
# start two cycles before its end. The design can reach that start. All flops
# except the counters have their reset values and hold them while nothing
# happens on the link, so the counter reaches this value from 0 in steps of one.
set counts {dut.requester.sendPatternCounter u_fv.ms_cycle_count \
  u_fv.low_cycle_count}
set flops {}
foreach f [get_design_info -list flop] {
  lappend flops [regsub {\[[\d:]+\]$} $f {}]
}
proc rest {values} {
  global flops counts
  set all {}
  foreach f [lsort -unique $flops] {
    if {$f in $counts} continue
    set v [expr {[dict exists $values $f] ? [dict get $values $f] : 0}]
    lappend all "$f == $v"
  }
  return "([join $all { && }])"
}
set on [rest {inState 1 dut.requester.isSendingPattern 1 u_fv.on_period 1}]
append on { && u_fv.low_cycle_count == 0}
set off "[rest {inState 1 u_fv.has_sent 1}] &&\
  u_fv.low_cycle_count == u_fv.ms_cycle_count"
set same {dut.requester.sendPatternCounter == u_fv.ms_cycle_count}
set left {u_fv.ms_cycle_count < u_inv.LAST_MS_CYCLE}
set quiet {!timeout && !rx_valid && !req_tx_ready && !resp_tx_ready &&
  !tx_word_starts}
set ck {@(posedge clk) disable iff (rst)}
assert -name h_on_starts "$ck
  \$fell(rst) |-> $on && $same && u_fv.ms_cycle_count == 0"
assert -name h_on_goes "$ck $on && $same && $left && $quiet && !tx_idle |=>
  $on && $same && u_fv.ms_cycle_count == \$past(u_fv.ms_cycle_count) + 1"
assert -name h_off_goes "$ck $off && $same && $left && $quiet && tx_idle |=>
  $off && $same && u_fv.ms_cycle_count == \$past(u_fv.ms_cycle_count) + 1"
prove -property {<embedded>::h_on_* <embedded>::h_off_*} -time_limit 5m

# Starts a task two cycles before the end of a millisecond and searches from
# there. The rules on time are also checked there, so an end that is one cycle
# early or late shows in a trace. Their proof is the proof from reset below.
proc late {name start goals} {
  global given same timed
  set kept [lsearch -all -inline -not $given *assume_starts_in_reset]
  task -create $name -source_task <embedded> -copy_stopats \
    -copy [concat $goals $timed $kept]
  assume -bound 1 -name ${name}::assume_late_start \
    "!rst && $start && $same && u_fv.ms_cycle_count == u_inv.LAST_MS_CYCLE - 1"
  foreach p $timed {
    set p [regsub {^[^:]*::} $p ${name}::]
    prove -property $p -max_trace_length 10 -time_limit 5m
    if {[get_status $p] eq "cex"} { error "$p fails" }
  }
}
# First low cycle must be reachable from the end of the pattern
late late_on $on {}
cover -name late_on::low_starts \
  "@(posedge clk) !rst && $off && $same && u_fv.ms_cycle_count == 0"
prove -property late_on::low_starts -time_limit 5m
if {[get_status late_on::low_starts] ne "covered"} {
  error "the low millisecond is not reachable from the end of the pattern"
}
set ends {pattern_sent_again|detect_(off|late)|search_off|low_whole|h_off_|}
append ends {inv_(low|ends|waits)}
set after [lsearch -all -inline -regexp \
  [get_property_list -include {type cover}] $ends]
late late_off $off $after
prove -property [string map {<embedded>:: late_off::} $after] -time_limit 5m
foreach p $after {
  cover -disable $p
  set result_task($p) late_off
}

prove -task <embedded> -time_limit 20m
