# Finds the open coverage items that any input sequence can reach. The design
# runs alone, with free inputs and without assumptions
set elab $env(PROOF_BUILD)
source $elab/target.tcl
set fh [open $elab/rtl/filelist.f]; set files {}
foreach l [split [read $fh] \n] {
  set l [string trim $l]
  if {$l ne "" && ![string match #* $l]} { lappend files $elab/rtl/$l }
}
close $fh
analyze -sv12 $elab/verif_cfg_pkg.sv
analyze -sv12 {*}$files $env(PROOF_ITEMS).sv
elaborate -top $TOP -bbox_a 65536
# The two questions need two runs. An item is only unreachable if no input can
# cause it for any value of the flops without a reset and for any order of the
# clock edges. Several clocks are therefore free inputs, and only the first one
# runs during the reset
#
# Reachable item needs a real start state. The clocks run in step and the
# flops without a reset start at 0, so a bit is 1 only if an event set it
if {[info exists env(PROOF_OF_REACHABLE)]} {
  foreach c $CLOCKS { clock $c }
  set fh [open reset.seq w]
  foreach r $RESETS { puts $fh "$r 1'b1" }
  puts $fh "8\n$"
  close $fh
  reset -sequence reset.seq -non_resettable_regs 0
} elseif {[llength $CLOCKS] == 1} {
  clock $CLOCKS
  # Reset may be asserted again at any time. A value for it after the last
  # count would be forced during the whole proof
  set fh [open reset.seq w]
  foreach r $RESETS { puts $fh "$r 1'b1" }
  puts $fh "8\n$"
  close $fh
  reset -sequence reset.seq
} else {
  clock -none
  set fh [open reset.seq w]
  foreach r $RESETS { puts $fh "$r 1'b1" }
  foreach c [lrange $CLOCKS 1 end] { puts $fh "$c 1'b0" }
  for {set i 0} {$i < 8} {incr i} {
    puts $fh "[lindex $CLOCKS 0] 1'b0\n1\n[lindex $CLOCKS 0] 1'b1\n1"
  }
  puts $fh "[lindex $CLOCKS 0] 1'b0\n1\n$"
  close $fh
  reset -sequence reset.seq
}
# No result counts from a run in which one of these stays unreachable
foreach r $RESETS { cover -name "control:$r" "$r ##1 !$r ##1 $r" }
set_proofgrid_max_jobs $env(PROOF_JOBS)
set n 0
foreach i [get_design_info -list instance -silent] {
  if {![string match *u_open $i]} continue
  set w [get_signal_info -width $i.hit]
  for {set b 0} {$b < $w} {incr b} {
    cover -name "item:$i:$b" "$i.hit\[$b\]"
    incr n
  }
}
puts "items $n assumptions [llength [get_property_list -include {type assume}]]"
set_prove_time_limit $env(PROOF_LIMIT)
prove -all
foreach r $RESETS {
  set status [get_property_info <embedded>::control:$r -list status]
  puts "control $r $status"
  if {$status ne "covered"} {
    puts "ERROR $r never comes again, so none of the results count"
    exit -force 1
  }
}
set fh [open result.txt w]
foreach p [get_property_list -include {type cover}] {
  if {[string match *control:* $p]} { continue }
  puts $fh "$p [get_property_info $p -list status]"
}
close $fh
puts DONE
exit -force
