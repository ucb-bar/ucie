# Waives coverage holes with a reason. A hole matches on its status, its cover
# item type, a module regexp and a regexp on its description, expression or
# source location. `status` may list several values, as two builds or two runs
# of one view can report the same item differently. An item with the status
# checked is never waived. Listing it only allows a run in which the proof cores
# reach the items to pass. A waiver that matches nothing is stale and fails the
# run, but only after the reports are written, as the measurement can take
# hours.
proc cov_waive {status item_type module_pattern text_pattern reason} {
  cov_waive_if $status $item_type $module_pattern $reason $text_pattern {
    return "[dict get $item description] [dict get $item expression]\
      [dict get $item source_location]"
  }
}

# Like `cov_waive`, but matches the RTL text of the whole statement that
# contains the item, or only its first line if scope is `line`. For items that
# the tool doesn't name, since a line number would point at another statement
# after an RTL change.
proc cov_waive_src {status item_type module_pattern scope text_pattern reason} {
  set body [expr {$scope eq "line" ? {
    return [lindex [cov_source [dict get $item file]] [cov_line_index $item]]
  } : {
    return [cov_statement $item]
  }}]
  cov_waive_if $status $item_type $module_pattern $reason $text_pattern $body
}

proc cov_source {file} {
  global cov_source_cache
  if {![info exists cov_source_cache($file)]} {
    set file_handle [open $file]
    set cov_source_cache($file) [split [read $file_handle] "\n"]
    close $file_handle
  }
  return $cov_source_cache($file)
}

proc cov_line_index {item} {
  if {![regexp {\((\d+),} [dict get $item source_location] -> line_number]} { return -1 }
  return [expr {$line_number - 1}]
}

proc cov_statement {item} {
  set source_lines [cov_source [dict get $item file]]
  set line_index [cov_line_index $item]
  if {$line_index < 0} { return "" }
  set first_line $line_index
  while {$first_line > 0 && ![regexp {(;|\mbegin|\mend)\s*$} \
         [regsub {//.*} [lindex $source_lines [expr {$first_line - 1}]] {}]]} { incr first_line -1 }
  set last_line $line_index
  while {$last_line < [llength $source_lines] - 1 && ![regexp {;\s*$} [lindex $source_lines \
    $last_line]]} {
    incr last_line
  }
  return [regsub -all {\s+} [join [lrange $source_lines $first_line $last_line] " "] " "]
}

# Items of one status, read once for each run, as a long list takes long to
# fetch
proc cov_list {status args} {
  global cov_list_cache
  set cache_key "$status $args"
  if {![info exists cov_list_cache($cache_key)]} {
    set cov_list_cache($cache_key) [check_cov -list -status $status {*}$args -silent]
  }
  return $cov_list_cache($cache_key)
}

# Items that a waiver names, each as a dict. `body` builds the text to
# match.
proc cov_match {statuses item_type module_pattern text_pattern body} {
  set hits {}
  foreach wanted_status $statuses {
    foreach item_fields [cov_list [string tolower $wanted_status]] {
      set item [dict create {*}$item_fields]
      if {[dict get $item cover_item_type] ne $item_type} continue
      if {![regexp "^($module_pattern)\$" [dict get $item module]]} continue
      if {![regexp -- $text_pattern [apply [list item $body] $item]]} continue
      dict set item listed_as [string tolower $wanted_status]
      lappend hits $item
    }
  }
  return $hits
}

# Reason may name the check that covers the item, or the assumption that the
# tool's verdict rests on. The assumption has to be enabled in this run. The
# check has to have passed in the last run of every target that has it, this one
# included, so these targets have to run first.
proc cov_named {reason} {
  global cov_unproven
  foreach rule_name [regexp -all -inline {\m(?:assert|assume|cover)_\w+} $reason] {
    if {[string match assume_* $rule_name]} {
      set is_assumed [llength [get_property_list -include \
        [list type assume name "*$rule_name"]]]
      if {!$is_assumed} { lappend cov_unproven "$rule_name is not assumed in this run" }
      continue
    }
    set results [cov_results $rule_name]
    if {![llength $results]} { lappend cov_unproven "$rule_name is in no run's status.txt" }
    foreach {target_name result} $results {
      if {$result ni {proven covered}} { lappend cov_unproven "$rule_name is $result in \
        $target_name" }
    }
  }
}

# Targets that have a property of this name, and the last result of each.
# The flow keeps them in <target>/<check>, a run by hand is next to this one.
proc cov_results {name} {
  global verif_root env cov_status
  if {![info exists cov_status]} {
    set cov_status [dict create]
    set file_handle [open $verif_root/targets.txt]
    set targets [split [string trim [read $file_handle]] "\n"]
    close $file_handle
    foreach target_name $targets {
      set status_file status.txt
      if {$target_name ne $env(VERIF_TARGET)} {
        set status_file {}
        foreach candidate [glob -nocomplain ../../$target_name/{proofs,coverage}/status.txt \
                     ../$target_name{,-cov}/status.txt] {
          if {$status_file eq "" || [file mtime $candidate] > [file mtime $status_file]} {
            set status_file $candidate
          }
        }
        if {$status_file eq ""} continue
      }
      foreach line [split [string trim [join [cov_source $status_file] "\n"]] "\n"] {
        if {[lindex $line 1] ni {assert cover}} continue
        # Left to another target of the block, whose own result is read as well
        if {[lindex $line 2] eq "elsewhere"} continue
        set rule_name [regsub {.*(\.|::)} [lindex $line 0] {}]
        dict lappend cov_status $rule_name $target_name [lindex $line 2]
        dict lappend cov_status $target_name:[lindex $line 0] $target_name [lindex $line 2]
      }
    }
  }
  if {![dict exists $cov_status $name]} { return {} }
  return [dict get $cov_status $name]
}

# Rule name that several instances share is looked up for one instance at a
# time, each in the target that proves it
proc cov_named_in {target_name rules} {
  global cov_unproven cov_status
  cov_results {}
  foreach rule_name $rules {
    set result_keys [dict keys $cov_status $target_name:*.$rule_name]
    if {![llength $result_keys]} { lappend cov_unproven "$rule_name is in no status.txt of \
      $target_name" }
    foreach result_key $result_keys {
      foreach {found_target result} [dict get $cov_status $result_key] {
        if {$result ne "proven"} { lappend cov_unproven "$rule_name is $result in $target_name" }
      }
    }
  }
}

proc cov_add_waiver {hits item_ids name reason} {
  global cov_stale_waivers
  cov_named $reason
  if {![llength $hits]} {
    lappend cov_stale_waivers $name
    puts "cov_waive matched nothing: $name"
    return
  }
  if {![llength $item_ids]} {
    puts "cov_waive leaves nothing to waive: $name"
    return
  }
  cov_add $item_ids $reason
}

# Adds the waiver and writes each item it covers to cov_waived.txt, which lists
# what each reason applies to
proc cov_add {item_ids reason} {
  global cov_item_text cov_waived_handle
  if {![info exists cov_waived_handle]} { set cov_waived_handle [open cov_waived.txt w] }
  if {![info exists cov_item_text]} {
    foreach status {unchecked undetectable uncovered unreachable unprocessed} {
      foreach item_text [cov_list $status] {
        set item [dict create {*}$item_text]
        set cov_item_text([dict get $item cid]) [join [list \
          [dict get $item cover_item_type] [dict get $item module] \
          [dict get $item description]] " | "]
      }
    }
  }
  set item_ids [lsort -unique $item_ids]
  foreach item_id $item_ids {
    set waived_text [expr {[info exists cov_item_text($item_id)] ? $cov_item_text($item_id) : \
      $item_id}]
    puts $cov_waived_handle "$waived_text | $reason"
  }
  flush $cov_waived_handle
  check_cov -waivers -add -comment $reason -cover_item_id $item_ids
}

proc cov_waive_if {status item_type module_pattern reason text_pattern body} {
  set item_ids {}
  set hits [cov_match $status $item_type $module_pattern $text_pattern $body]
  foreach item $hits {
    if {[dict get $item listed_as] ne "checked"} { lappend item_ids [dict get $item cid] }
  }
  cov_add_waiver $hits $item_ids "$item_type $module_pattern $text_pattern" $reason
}

# Splits a net's name into its base and the bit ranges after it, each as
# {high low}
proc cov_bits {net} {
  set base_name $net
  set bit_ranges {}
  while {[regexp {^(.*\S)\[(\d+)(?::(\d+))?\]$} $base_name -> base_name high_bit low_bit]} {
    if {$low_bit eq ""} { set low_bit $high_bit }
    set bit_ranges [linsert $bit_ranges 0 [list $high_bit $low_bit]]
  }
  return [list $base_name $bit_ranges]
}

# Checks whether two sets of ranges on the same base share a bit. A missing
# range stands for the whole range.
proc cov_share_bit {ranges_a ranges_b} {
  foreach range_a $ranges_a range_b $ranges_b {
    if {$range_a eq "" || $range_b eq ""} break
    if {[lindex $range_a 0] < [lindex $range_b 1] || [lindex $range_b 0] < [lindex $range_a 1]} {
      return 0
    }
  }
  return 1
}

# Collects the readers, which are the outputs, the inputs of black boxes, as
# these are read inside, and all nets that an assert, assume or cover depends
# on. The tool gives the nets of each property, through flops.
proc cov_find_readers {} {
  global cov_reader cov_ports cov_blocks
  array set cov_reader {}
  foreach port_name [get_design_info -list output bbox_in_instance_port -silent] {
    lassign [cov_bits $port_name] base_name bit_ranges
    lappend cov_reader($base_name) $bit_ranges "output $port_name"
  }
  foreach type {assert assume cover} {
    foreach property [get_property_list -include [list type $type]] {
      if {[regexp {:precondition\d+$} $property]} continue
      foreach net [get_fanin -transitive $property -env -silent] {
        if {[info exists seen($net)]} continue
        set seen($net) 1
        lassign [cov_bits $net] base_name bit_ranges
        lappend cov_reader($base_name) $bit_ranges "$type [regsub {^.*::} $property {}]"
      }
    }
  }
  # Block directly below the wrapper has its own ports, and firtool turns an
  # output that the wrapper leaves open into a plain wire
  set cov_blocks {}
  foreach block [get_design_info -list instance -depth 1 -silent] {
    if {$block eq "u_fv"} continue
    lappend cov_blocks $block
    foreach port_name [get_design_info -instance $block -list input output -silent] {
      set cov_ports($block.[regsub {^.*\.} $port_name {}]) 1
    }
  }
}

# Readers of a signal through any number of flops, or nothing. An assume or
# a cover on an input of the target is no reader, as it only constrains the
# stimulus. If the design doesn't use an input at all, the same applies to the
# checker's registers that depend on it.
proc cov_readers_of {signal} {
  global cov_reader cov_ports cov_blocks cov_fan_cache
  if {![info exists cov_reader]} cov_find_readers
  if {[info exists cov_fan_cache($signal)]} { return $cov_fan_cache($signal) }
  set readers {}
  if {[catch {get_fanout -transitive $signal -env -silent} nets]} {
    set readers [list "a net the tool can't follow"]
    set nets {}
  }
  set nets [linsert $nets 0 $signal]
  set unused 1
  foreach net $nets {
    if {![string match u_fv.* $net] && ![cov_is_input $net]} {
      set unused 0
      break
    }
  }
  foreach net $nets {
    lassign [cov_bits $net] base_name bit_ranges
    if {[info exists cov_reader($base_name)]} {
      foreach {read_range reader} $cov_reader($base_name) {
        if {[regexp {^(assume|cover) } $reader] &&
            ($unused || [cov_is_input $net])} continue
        if {[cov_share_bit $bit_ranges $read_range]} { lappend readers $reader; break }
      }
    }
    if {[regexp {^(\w+)\.(io_\w+?)(_0)?$} $base_name -> block port] &&
        $block in $cov_blocks && ![info exists cov_ports($block.$port)]} {
      lappend readers "open port $block.$port"
    }
  }
  return [set cov_fan_cache($signal) [lsort -unique $readers]]
}

proc cov_is_input {net} {
  global cov_input_cache
  if {![info exists cov_input_cache($net)]} {
    # Whole memory is no input, and the tool can't list its equivalent nets
    if {[catch {get_signal_info -equiv $net} equivalents]} {
      return [set cov_input_cache($net) 0]
    }
    set driver [lindex $equivalents end]
    set cov_input_cache($net) \
      [expr {[get_signal_info [lindex [cov_bits $driver] 0]] eq "input"}]
  }
  return $cov_input_cache($net)
}

# firtool drops a port from a block if nothing in the build reads it. Returns
# whether the port was dropped in the RTL of the target that builds the parent
# of the block. That RTL has to exist.
proc cov_port_dropped {parent reader} {
  global elab_dir
  if {![regexp {^open port (\w+)\.(\w+)$} $reader -> instance port]} { return 0 }
  set module_name [get_design_info -instance $instance -list module_name -silent]
  # With VERIF_DESIGNS the RTL is in the folders of Mill
  set rtl_file [lindex [glob -nocomplain $elab_dir/../$parent/rtl/$module_name.sv \
    $elab_dir/../../$parent/rtl.dest/rtl/$module_name.sv] 0]
  if {$rtl_file eq ""} { error "$parent has no RTL built with $module_name" }
  regexp {module .*?\);} [join [cov_source $rtl_file] "\n"] ports
  return [expr {![regexp "\\m$port\\M" $ports]}]
}

# Pin that an item drives if it is in the port list of a block, or nothing
proc cov_item_pin {item} {
  set source_lines [cov_source [dict get $item file]]
  set pin {}
  for {set line_index [cov_line_index $item]} {$line_index >= 0} {incr line_index -1} {
    set line [lindex $source_lines $line_index]
    if {$pin eq "" && [regexp {^\s*\.(\w+)\M} $line -> pin]} continue
    if {[regexp {^\s*\w+ (\w+) \(\s*(//.*)?$} $line -> block]} {
      if {$pin eq ""} { return {} }
      set instance [dict get $item instance]
      if {$instance in {{} {{}}}} { return [list $block.$pin] }
      return [list $instance.$block.$pin]
    }
    if {[regexp {;|\mbegin\M} [regsub {//.*} $line {}]]} { return {} }
  }
  return {}
}

# Signals of an item. A toggle names its bit, any other item stands for the
# signals that its statement assigns.
proc cov_item_sigs {item} {
  if {[dict get $item cover_item_type] eq "toggle"} {
    regexp {"([^"]+)"} [dict get $item description] -> signal
    return [list $signal]
  }
  set instance [dict get $item instance]
  set signals [cov_item_pin $item]
  if {[llength $signals]} { return $signals }
  foreach {- signal} [regexp -all -inline {(\w+)(?:\[[^\]]*\])*\s*(?:<=|=)[^=]} \
                   [cov_statement $item]] {
    lappend signals [expr {$instance in {{} {{}}} ? $signal : "$instance.$signal"}]
  }
  return [lsort -unique $signals]
}

# Waives items that nothing reads, after the tool has proven it. The item has to
# lie outside the cone of every assert and every output, and no signal it sets
# may reach an output, a black box or a property through any number of flops. An
# item that fails this remains a hole and also fails the run, as its reason is
# wrong. A port that the wrapper leaves open may still be read by the parent of
# the block, so it fails as well, unless `parent` names the target that builds
# the parent and the port was dropped from that RTL.
proc cov_waive_no_reader {item_type module_pattern text_pattern reason {parent ""}} {
  global cov_read_waivers
  foreach item_text [cov_list undetectable -exclude output_coi] {
    set outside_output_cone([dict get [dict create {*}$item_text] cid]) 1
  }
  set item_ids {}
  set hits [cov_match undetectable $item_type $module_pattern $text_pattern {
    if {[dict get $item cover_item_type] eq "toggle"} {
      return [dict get $item description]
    }
    return "[dict get $item description] [dict get $item expression] [cov_statement $item]"
  }]
  foreach item $hits {
    set readers {}
    if {![info exists outside_output_cone([dict get $item cid])]} { set readers {{an output}} }
    set signals [cov_item_sigs $item]
    if {![llength $signals]} { lappend readers "an item with no signal to follow" }
    foreach signal $signals {
      foreach reader [cov_readers_of $signal] {
        if {$parent eq "" || ![cov_port_dropped $parent $reader]} {
          lappend readers $reader
        }
      }
    }
    if {[llength $readers]} {
      lappend cov_read_waivers "[dict get $item description] is read by\
        [join [lrange [lsort -unique $readers] 0 3] {, }]"
    } else {
      lappend item_ids [dict get $item cid]
    }
  }
  cov_add_waiver $hits $item_ids "$item_type $module_pattern $text_pattern" \
    "$reason. The tool proves that no output and no property reads it."
}

# Chisel writes a register that holds its value as an empty branch, which has no
# logic to check. The source shows that the branch is empty.
proc cov_waive_empty {module_pattern} {
  set item_ids {}
  set hits [cov_match undetectable branch $module_pattern {^true part} {
    return [dict get $item description]
  }]
  foreach item $hits {
    set source_lines [cov_source [dict get $item file]]
    set line_index [cov_line_index $item]
    while {$line_index >= 0 && $line_index < [llength $source_lines] - 1 &&
           ![regexp {(;|\mbegin)\s*$} [lindex $source_lines $line_index]]} { incr line_index }
    if {[regexp {\mbegin\s*$} [lindex $source_lines $line_index]] &&
        [regexp {^\s*end\s*$} [lindex $source_lines [expr {$line_index + 1}]]]} {
      lappend item_ids [dict get $item cid]
    }
  }
  if {![llength $item_ids]} { set hits {} }
  cov_add_waiver $hits $item_ids "empty branch $module_pattern" \
    "A branch with nothing in it, as the register holds"
}

# Sideband client reads only some bits of each 128-bit message. Waives the
# toggles of all other bits of `signal` in each module, after the tool has
# proven that a reserved bit reaches nothing. The bits that the client reads are
# given as {lo hi} ranges.
proc cov_waive_unread {module_patterns signal read_ranges reason} {
  set unread_bits {}
  for {set bit_index 0} {$bit_index < 128} {incr bit_index} {
    set is_read 0
    foreach read_range $read_ranges {
      if {$bit_index >= [lindex $read_range 0] && $bit_index <= [lindex $read_range 1]} { set \
        is_read 1 }
    }
    if {!$is_read} { lappend unread_bits $bit_index }
  }
  foreach module_name $module_patterns {
    cov_waive_no_reader toggle $module_name "$signal\\\[([join $unread_bits |])\\\]\"" $reason
  }
}

# Rows of the target's conn.csv, each as a dict of its name, the source pin,
# the destination pin and how the two compare, which is always equal, equal
# under a condition or equal once the source has settled. No row counts until
# the connectivity app has proven every row on this RTL and with this file.
# run_formal.sh runs the app before a coverage run.
proc cov_conn_rows {} {
  global target_dir
  foreach file_name {inputs.txt conn/inputs.txt} {
    if {![file exists $file_name]} { error "conn.csv has no connectivity run" }
    set file_handle [open $file_name]
    # Checker may differ, the RTL and the rows may not
    set inputs_read($file_name) [lsearch -all -inline -regexp [split [read $file_handle] "\n"] \
                    {  (rtl/|target\.tcl|verif_cfg_pkg\.sv|formal/.*conn\.csv)}]
    close $file_handle
  }
  if {$inputs_read(inputs.txt) ne $inputs_read(conn/inputs.txt)} {
    error "the connectivity run read other RTL or another conn.csv"
  }
  set file_handle [open conn/status.txt]
  foreach line [split [string trim [read $file_handle]] "\n"] {
    if {[lindex $line 2] ne "proven"} { error "conn.csv row not proven, $line" }
    # Tool appends the latency to the name of a row that has one
    set proven([regsub {:_\d+$} [regsub {^.*conn:} [lindex $line 0] {}] {}]) 1
  }
  close $file_handle
  set rows {}
  foreach row [read_list $target_dir/conn.csv {}] {
    lassign [split $row ,] kind name source_instance source_signal sink_instance sink_signal
    if {$kind eq "CONNECTION"} {
      if {![info exists proven($name)]} { error "conn.csv row $name not run" }
      lappend rows [dict create name $name from_instance $source_instance to_instance \
        $sink_instance \
        from [join [concat $source_instance $source_signal] .] to [join [concat $sink_instance \
        $sink_signal] .] when always]
    } else {
      set last_row [lindex $rows end]
      if {$name eq "CONDITION"} { dict set last_row when condition }
      if {$name eq "LATENCIES"} { dict set last_row when settled }
      lset rows end $last_row
    }
  }
  return $rows
}

# Every net connected to a signal by wires alone, its driver included
proc cov_wires {signal} {
  global cov_wires_cache
  if {![info exists cov_wires_cache($signal)]} {
    set driver [lindex [get_signal_info -equiv $signal] end]
    set cov_wires_cache($signal) \
      [linsert [get_signal_info -equiv -forward $driver] 0 $driver]
  }
  return $cov_wires_cache($signal)
}

# Checks whether another target owns the block of an instance, as named in
# cov_exclude.txt or blackbox.txt
proc cov_owned {instance} {
  global cov_skipped_modules blackbox_args cov_owned_cache
  if {$instance eq ""} { return 0 }
  if {![info exists cov_owned_cache($instance)]} {
    set module_name [get_design_info -instance $instance -list module_name -silent]
    set cov_owned_cache($instance) [expr {
      $module_name in $cov_skipped_modules || $module_name in $blackbox_args ||
      ([regexp {^(.*)\.[^.]+$} $instance -> parent_instance] && [cov_owned $parent_instance])}]
  }
  return $cov_owned_cache($instance)
}

# Tool gives a rule no credit for a wire that only repeats what the rule
# reads, or that only carries a signal between two blocks. Waives the wires that
# conn.csv proves, if a stimulus reaches them.
#
# Pin that always equals its source is waived. The driver of the source isn't,
# so a rule still has to check it. The whole path is waived only if nothing
# measured here drives it, as for an input of the target or an output of a block
# that another target owns, because the path has no logic to check. For a path
# with a condition only the source is waived, since the pin has another driver
# too. For a path through a synchronizer its flops are waived as well. `framed`
# names the rows whose condition is the valid that frames the pin. The pin has
# no meaning outside this valid, so its wires are waived too, with the select
# that drives them.
proc cov_waive_conn {{framed {}}} {
  foreach row [cov_conn_rows] {
    dict with row {
      if {$name in $framed} {
        lappend found $name
        foreach net [linsert [cov_wires $to] 0 $to ${to}_0] {
          lassign [cov_bits $net] base_name bit_ranges
          lappend path($base_name) $bit_ranges
          set frame($base_name) 1
        }
      }
      set nets {}
      set driver [lindex [get_signal_info -equiv $from] end]
      set is_source_bare [expr {[get_signal_info $driver] eq "input" ||
        [regexp {^(.*)\.[^.]+$} $driver -> instance] && [cov_owned $instance]}]
      set is_sink_owned [expr {[cov_owned $to_instance] ||
        "output" in [lmap net [cov_wires $to] {get_signal_info $net}]}]
      if {$is_source_bare && $is_sink_owned} { lappend nets {*}[cov_wires $from] }
      if {$when ne "condition"} {
        lappend nets $to ${to}_0
        if {$is_source_bare && $is_sink_owned} { lappend nets {*}[cov_wires $to] }
      }
      if {$when eq "settled"} {
        set fanout_nets [get_fanout -transitive $from -env -silent]
        foreach net [get_fanin -transitive $to -env -silent] {
          if {$net in $fanout_nets} { lappend nets $net }
        }
      }
      foreach net $nets {
        lassign [cov_bits $net] base_name bit_ranges
        lappend path($base_name) $bit_ranges
      }
    }
  }
  foreach net $framed {
    if {![info exists found] || $net ni $found} { error "conn.csv has no $net" }
  }
  set item_ids {}
  foreach status {unchecked undetectable} {
    foreach item_text [cov_list $status] {
      set item [dict create {*}$item_text]
      set item_type [dict get $item cover_item_type]
      if {$item_type ni {toggle statement branch}} continue
      if {[string tolower [dict get $item stimuli_status]] ne "covered"} continue
      set signals [cov_item_sigs $item]
      if {![llength $signals]} continue
      set is_all_on_path 1
      foreach signal $signals {
        lassign [cov_bits $signal] base_name bit_ranges
        set is_on_path 0
        if {[info exists path($base_name)] &&
            ($item_type ne "branch" || [info exists frame($base_name)])} {
          foreach bit_range $path($base_name) {
            if {[cov_share_bit $bit_ranges $bit_range]} { set is_on_path 1; break }
          }
        }
        if {!$is_on_path} { set is_all_on_path 0; break }
      }
      if {$is_all_on_path} { lappend item_ids [dict get $item cid] }
    }
  }
  puts "cov_waive_conn waives [llength $item_ids] items"
  if {[llength $item_ids]} {
    cov_add $item_ids "Wiring the connectivity app proves in conn.csv"
  }
}

# Pin of a black box is the end of a wire, and a rule reads that wire through
# its own tap. Waives the toggle of a pin if the tool finds it on the same net
# as a checked one.
proc cov_waive_same_wire {} {
  foreach item_text [cov_list checked] {
    set item [dict create {*}$item_text]
    if {[dict get $item cover_item_type] ne "toggle"} continue
    lassign [cov_bits [lindex [cov_item_sigs $item] 0]] base_name bit_ranges
    lappend checked_ranges($base_name) $bit_ranges
  }
  set item_ids {}
  foreach status {unchecked undetectable} {
    foreach item_text [cov_list $status] {
      set item [dict create {*}$item_text]
      if {[dict get $item cover_item_type] ne "toggle"} continue
      if {[string tolower [dict get $item stimuli_status]] ne "covered"} continue
      if {![cov_owned [dict get $item instance]]} continue
      set signal [lindex [cov_item_sigs $item] 0]
      foreach net [cov_wires $signal] {
        lassign [cov_bits $net] base_name bit_ranges
        if {![info exists checked_ranges($base_name)]} continue
        set is_same_bits 0
        foreach bit_range $checked_ranges($base_name) { if {$bit_range eq $bit_ranges} { set \
          is_same_bits 1; break } }
        if {$is_same_bits} { lappend item_ids [dict get $item cid]; break }
      }
    }
  }
  puts "cov_waive_same_wire waives [llength $item_ids] items"
  if {[llength $item_ids]} {
    cov_add $item_ids "A pin on the same net as one a rule checks"
  }
}
