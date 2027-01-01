# Some checks are proven only in a separate task, where an assume is off or an
# extra one is on. The coverage measurement covers the main task alone, so items
# that only those checks read are reported as holes. A target names such tasks
# in cov_tasks.txt, one on each line. An item is removed from the holes if one
# of these tasks both reaches and checks it.

# Returns the reason why a task can't count, or nothing. An assert that isn't
# proven checks nothing, and a cut signal allows behavior that the design
# doesn't have.
proc cov_task_unfit {task_name} {
  if {[llength [stopat -task $task_name -list]]} { return "it has cut signals" }
  set checks [get_property_list -task $task_name -include {type assert}]
  if {![llength $checks]} { return "it has no check" }
  foreach property $checks {
    set status [get_status $property]
    if {$status ne "proven"} { return "$property is $status" }
  }
  return {}
}

# Returns the number of cycles to reach an item in a task, or nothing. The tool
# creates the covers, two for a toggle as it has to rise and fall.
proc cov_task_reach {task_name item_id time_limit} {
  set covers_before [get_property_list -task $task_name -include {type cover}]
  check_cov -create_cover_item_property -task $task_name -cover_item_id $item_id
  set longest 0
  set new_covers {}
  foreach property [get_property_list -task $task_name -include {type cover}] {
    if {$property ni $covers_before} { lappend new_covers $property }
  }
  if {![llength $new_covers]} { return {} }
  prove -property $new_covers -time_limit $time_limit
  foreach property $new_covers {
    if {[get_status $property] ne "covered"} { return {} }
    set cycles [get_property_info $property -list min_length]
    if {$cycles > $longest} { set longest $cycles }
  }
  return $longest
}

# Takes the holes, each an item by its id, and returns those that remain. Each
# closed item is written to cov_task_items.txt with the task that closed it.
proc cov_close_in_tasks {tasks holes} {
  global cov_type cov_task_time
  if {![info exists cov_task_time]} { set cov_task_time 10m }
  set hole_count [dict size $holes]
  set file_handle [open cov_task_items.txt w]
  foreach task_name $tasks {
    if {$task_name ni [task -list]} { error "cov_tasks.txt names $task_name, which does not exist" }
    set reason [cov_task_unfit $task_name]
    if {$reason ne ""} {
      puts "Task $task_name closes no hole, $reason"
      continue
    }
    check_cov -measure -task $task_name -type $cov_type -time_limit $cov_task_time
    set closed_count 0
    foreach item_text [check_cov -list -task $task_name -status checked -silent] {
      set item_id [dict get [dict create {*}$item_text] cid]
      if {![dict exists $holes $item_id]} continue
      set cycles [cov_task_reach $task_name $item_id $cov_task_time]
      if {$cycles eq ""} continue
      set item [dict get $holes $item_id]
      puts $file_handle [join [list "$task_name, reached in $cycles cycles" \
        [dict get $item stimuli_status] [dict get $item checker_status] \
        [dict get $item cover_item_type] [dict get $item module] \
        [dict get $item file]:[dict get $item source_location] \
        [dict get $item description] [dict get $item expression]] " | "]
      dict unset holes $item_id
      incr closed_count
    }
    puts "Task $task_name closes $closed_count of $hole_count holes, see cov_task_items.txt"
  }
  close $file_handle
  return $holes
}
