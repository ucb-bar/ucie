# Empty queue outputs the content of its memory, so the packet at the head of
# the send queue of SidebandInterfaceNode is unknown while the queue is empty.
# Two control checks read its opcode, and they get a queue that isn't empty as a
# precondition. Every use of the packet is then followed wire by wire while the
# queue is empty, up to the point where nothing unknown passes. A flop that
# loads the packet or an output that shows it fails.

proc xprop_queue {node} {
  global xprop_walk
  set full "$node._txDequeue_io_out_valid"
  set heads [list $node._txDequeue_io_out_bits $node.txPacket]
  task -create XP_queue -source_task <embedded> -copy_assumes \
    -copy_stopats -copy_abstractions all
  foreach head $heads {
    set tail [lindex [split $head .] end]
    set old_checks {}
    foreach property [get_property_list -task XP_control] {
      if {[string first "${node}__${tail}\[4:0\]__" $property] >= 0} {
        lappend old_checks $property
      }
    }
    if {[llength $old_checks] != 1} { error "[llength $old_checks] checks on $head" }
    assert -remove $old_checks
    check_xprop -create -to "$head\[4:0\]" -precond $full -task XP_queue \
      -name ${tail}_known
  }
  # Failing check during this walk only means that it continues, so these
  # proofs have a separate log. The checks at the end points are created again
  # for the flow to prove and count, as it ignores properties that are already
  # proven or failed.
  redirect -file xprop_queue_walk.txt -force \
    [list xprop_queue_walk $node $full $heads]
  lassign $xprop_walk ends seen
  foreach end_point $ends {
    lassign $end_point to name precond
    check_xprop -create -to $to -task XP_queue -name $name -precond $precond
  }
  puts "XPROP queue: [llength $ends] uses to prove, followed $seen signals"
}

proc xprop_queue_walk {node full heads} {
  global xprop_walk
  # Flop shows the loaded value a cycle later, when the queue may be full
  set flops [get_design_info -list flop latch -silent]
  set empty "!$full"
  set was_empty "\$past($empty)"
  set walk $heads
  set seen $heads
  set ends {}
  while {[llength $walk]} {
    set walk [lassign $walk signal]
    foreach load [get_fanout $signal] {
      set load [regsub {\[[^]]*\]$} [string trim $load "{}"] {}]
      if {$load in $seen || [regexp {(^|\.)u_\w+\.} $load]} continue
      lappend seen $load
      set name gated_[string map {. _} [string range $load \
        [string length $node.] end]]
      set precond [expr {$load in $flops ? $was_empty : $empty}]
      check_xprop -create -to $load -task XP_queue -name $name -precond $precond
      check_xprop -prove -property XP_queue::$name
      set known [expr {[get_status XP_queue::$name] eq "proven"}]
      assert -remove XP_queue::$name
      # Flop, or an output of the target, has to remain known
      if {$known || $load in $flops || ![string match *.* $load]} {
        lappend ends [list $load $name $precond]
      } else { lappend walk $load }
    }
  }
  set xprop_walk [list $ends [llength $seen]]
}
