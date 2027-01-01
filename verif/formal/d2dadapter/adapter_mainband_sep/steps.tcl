# Proof helpers depend on each other, so all are proven together by
# induction from any state that satisfies them. A bounded run from reset then
# covers the first steps, and with both the tool reports them as proven. This
# takes minutes, while a proof of each helper from reset takes hours. A target
# sources this file with its own bind file in `names`.

# Synchronizer models and the helpers both keep copies of the values that a
# first flop may hold. The copies are proven equal here. A coverage run has no
# models, and there the flop itself is the copy.
set ties {}
proc tie {flop new old} {
  global ties freed
  if {$flop in $freed} {
    regsub {([^.]+)$} $flop {u_skew_\1} m
    set e "$m.d1 == $new && $m.d2 == $old && !$m.g1"
  } else {
    set e "$flop == $new"
  }
  set n tie_[llength $ties]
  assert -name $n $e
  lappend ties <embedded>::$n
}
foreach p [get_property_list -include \
    {name *.assert_adapter_mainband_inv_one_change_in_synchronizer}] {
  regsub {^.*::} $p {} p
  regsub {^\w+View\.} $p {} p
  regsub {\.assert_adapter_mainband_inv_one_change_in_synchronizer$} $p {} fact
  regsub {\.\w+$} $fact {} level
  tie $level.out_REG $fact.there_new $fact.there_old
  tie $level.settled_REG $fact.back_new $fact.back_old
}
set gate dut.u_gate_inv
foreach {flop copy} {rxClockWatch.flip_REG flip rxClockWatch.echo_REG sign
    rxDevice_late_REG late rxGate.echo_REG echo rxGate.busy_REG busy
    rxGate.isOpen_REG is_open rx_io_over_REG gone} {
  tie dut.$flop $gate.${copy}_new $gate.${copy}_old
}
for {set i 0} {$i < 6} {incr i} {
  set at [expr {$i == 0 ? "" : "_[expr {3 * $i}]"}]
  tie dut.records.seen_REG$at dut.u_rest_inv.written_new\[$i\] \
    dut.u_rest_inv.written_old\[$i\]
}
# Error of each Lane, whose later flops follow the first one
set stages {}
for {set i 0} {$i < 64} {incr i} {
  lassign [lmap k {0 1 2} {
    set n [expr {3 * $i + $k}]
    string cat dut.errorBytes_REG [expr {$n == 0 ? "" : "_$n"}]
  }] first second third
  set was dut.u_errors_inv.was
  tie $first ${was}\[0\]\[$i\] ${was}\[1\]\[$i\]
  lappend stages "$first inside {${was}\[0\]\[$i\], ${was}\[1\]\[$i\]}" \
    "$second inside {${was}\[1\]\[$i\], ${was}\[2\]\[$i\]}" \
    "$third inside {${was}\[2\]\[$i\], ${was}\[3\]\[$i\]}"
}
assert -name tie_errors [join $stages " && "]
lappend ties <embedded>::tie_errors
# Retry settings, in the order of the bind
set fh [open $names]
regexp {\.stage_1\(\{(.*?)\}\)} [read $fh] -> regs
close $fh
set i [llength [regexp -all -inline {\w+} $regs]]
foreach r [regexp -all -inline {\w+} $regs] {
  incr i -1
  tie dut.$r dut.u_retry_inv.stage_new\[$i\] dut.u_retry_inv.stage_old\[$i\]
}
# End of a reset passes its flops one after the other
foreach d {tx rx} {
  set c clkRst_resets.io_out_${d}DivRst_catcher.io_sync_reset_chain.output_chain
  set e "(!$c.sync_0 || $c.sync_1)"
  if {"$c.sync_2" in $freed} {
    set m $c.u_skew_sync_2
    append e " && (!$c.sync_1 || $m.d2) && (!$m.d2 || $m.d1) && !$m.g1"
  } else {
    append e " && (!$c.sync_1 || $c.sync_2)"
  }
  assert -name tie_reset_$d $e
  lappend ties <embedded>::tie_reset_$d
}
prove -property $ties -engine_mode {Hp} -time_limit 60m

set facts [get_property_list -include {name *_inv.* type assert}]
foreach p $facts { assert -set_helper $p }
foreach steps {4 6 8} {
  set r [prove -property $facts -with_proven -sst $steps \
    -max_trace_length [expr {$steps + 1}] -engine_mode {Ht} -time_limit 60m]
  set breaks [dict get [concat $r] num_sst_traces]
  puts "STEPS $steps, $breaks facts break"
  if {$breaks == 0} { break }
}
prove -property $facts -with_proven -engine_mode {Ht} \
  -max_trace_length [expr {$steps + 4}] -time_limit 60m
prove -property $facts -with_proven -sst $steps -engine_mode {Hp} \
  -time_limit 60m
foreach p $facts { assert -clear_helper $p }
