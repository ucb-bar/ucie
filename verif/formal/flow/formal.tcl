# Loads one target's RTL and checkers, proves everything and writes one line per
# property to status.txt. run_formal.sh sets up the environment.

set verif_root $env(VERIF_ROOT)
set elab_dir $env(VERIF_ELAB)
# Targets are in layer folders, so this one is found by name. Only a target
# folder has an sva.f.
set target_dir {}
set found_dirs [exec find $verif_root/formal -type d -name $env(VERIF_TARGET)]
foreach item [split $found_dirs "\n"] {
  if {[file exists $item/sva.f]} { lappend target_dir $item }
}
if {[llength $target_dir] != 1} {
  error "target $env(VERIF_TARGET) found [llength $target_dir] times under formal"
}
set target_dir [lindex $target_dir 0]
source $elab_dir/target.tcl

# VERIF_APP picks the Jasper app. fpv proves the target, cov also measures
# coverage, xprop looks for X reaching control and outputs, lint runs
# Superlint on the RTL alone and conn proves the target's conn.csv. xprop,
# lint and conn set up before analyze.
set jasper_app fpv
if {[info exists env(VERIF_APP)]} { set jasper_app $env(VERIF_APP) }
set is_coverage_run [expr {$jasper_app eq "cov"}]
if {$jasper_app eq "xprop"} {
  check_xprop -init
  check_xprop -init_all_control true -init_all_data true -init_index true \
    -exclude_bind_hierarchies
}
if {$jasper_app eq "lint"} { check_superlint -init }
# Lint can check a single module of the target, with all its inputs free
set lint_module {}
if {$jasper_app eq "lint" && [info exists env(VERIF_LINT_MODULE)]} {
  set lint_module $env(VERIF_LINT_MODULE)
  set TOP $lint_module
}
if {$jasper_app eq "conn"} { check_conn -init }

# Filelist entries are relative to dir, which for the RTL is the list's own
# folder
proc read_list {path dir} {
  set files {}
  set file_handle [open $path]
  foreach line [split [read $file_handle] "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match "#*" $line]} continue
    lappend files [file join $dir $line]
  }
  close $file_handle
  return $files
}

# Undeclared names, oversized memories and duplicate declarations are errors. An
# undeclared name becomes a free wire, which can hide a failure. A memory above
# the size limit becomes a black box that returns any word, so the target has to
# raise the limit in elab_args.txt or name the memory in blackbox.txt. If a name
# is declared twice, only one of the two is driven, and a rule may read the
# other.
set_message -error VERI-2561
set_message -error VERI-9033
set_message -error VERI-2170
analyze -sv12 $elab_dir/verif_cfg_pkg.sv
analyze -sv12 {*}[read_list $elab_dir/rtl/filelist.f $elab_dir/rtl]
# sva.f lists the checker and the shared interfaces, all relative to formal.
# Lint and conn look at the RTL alone.
set rtl_only [expr {$jasper_app in {lint conn}}]
if {!$rtl_only} {
  # Build with flit formats has additional pins that the checker names
  set defines {}
  if {[info exists DEFINES]} {
    foreach define_name $DEFINES { lappend defines +define+$define_name }
  }
  # Some helpers read the synchronizer models, which not every run includes
  set skew [expr {$jasper_app ne "cov" && ![info exists env(VERIF_NO_SKEW)]}]
  if {$skew} { lappend defines +define+SYNC3_SKEW }
  analyze -sv12 {*}$defines {*}[read_list $target_dir/sva.f $verif_root/formal]
  # Any synchronizer may capture a bit a cycle late, as on a chip. The binds
  # come from the RTL, so a new Sync3 needs no change here. A coverage run
  # leaves the models out, since the measurement can't follow a path through an
  # assume, so it uses the same RTL with every synchronizer on time. The formal
  # run has the proofs with the models.
  if {!$skew} {
    exec touch sync3_skew.txt
  } else {
    # sync3_glitch.txt names the synchronizers whose input is logic instead of a
    # flop
    set glitch_list {}
    if {[file exists $target_dir/sync3_glitch.txt]} {
      set glitch_list $target_dir/sync3_glitch.txt
    }
    # Synchronizers that exist only in a build with flit formats
    if {[info exists DEFINES] && [file exists $target_dir/sync3_glitch_flits.txt]} {
      exec cat {*}$glitch_list $target_dir/sync3_glitch_flits.txt > sync3_glitch.txt
      set glitch_list sync3_glitch.txt
    }
    exec python3 $verif_root/formal/flow/sync3_skew.py $elab_dir/rtl sync3_skew.sv \
      {*}$glitch_list > sync3_skew.txt
    analyze -sv12 $verif_root/formal/flow/sync3_skew_model.sv sync3_skew.sv
  }
}

# Coverage run measures what the assumes allow the design to reach and what
# the proofs depend on. Parts of it have to be set up before elaborate. The
# checker and the synchronizer models are bound in and not measured.
# VERIF_COV_TYPE can request proof_core_high_precision or mutation in place of
# proof.
set cov_type proof
if {[info exists env(VERIF_COV_TYPE)]} { set cov_type $env(VERIF_COV_TYPE) }
# Target that checks the connection of blocks leaves the logic of each block
# to the target of that block. cov_exclude.txt names each such module and its
# target, which must exist.
set cov_skipped_modules {}
if {$is_coverage_run && [file exists $target_dir/cov_exclude.txt]} {
  foreach line [read_list $target_dir/cov_exclude.txt {}] {
    lassign $line module_name owner
    set found_dirs [exec find $verif_root/formal -type d -name $owner]
    if {$found_dirs eq "" || ![file exists [lindex $found_dirs 0]/sva.f]} {
      error "cov_exclude.txt gives $module_name to $owner, which is not a target"
    }
    lappend cov_skipped_modules $module_name
  }
}
# Reach run only measures what stimuli reach, in the narrower environment of
# the target's cov_reach.tcl. It proves and checks nothing. cov_merge.py merges
# it with a full run.
set is_reach_run [expr {$is_coverage_run && [info exists env(VERIF_COV_REACH)]}]
if {$is_coverage_run} {
  set skip_args {}
  if {[llength $cov_skipped_modules]} { set skip_args [list -exclude_module $cov_skipped_modules] }
  check_cov -init -model {statement branch expression toggle fsm} \
    -type [expr {$is_reach_run ? "stimuli" : [list stimuli $cov_type]}] \
    -exclude_bind_hierarchies {*}$skip_args \
    {*}[expr {[info exists env(VERIF_COV_OPTS)] ? $env(VERIF_COV_OPTS) : ""}]
}

# Target can leave modules out. Their outputs are free, and the checker
# assumes the rules they have to meet. Lint uses lint_blackbox.txt instead if it
# exists, so the top target can lint all the RTL while the other targets remain
# small enough for Superlint's proofs.
set blackbox_args {}
set blackbox_file $target_dir/blackbox.txt
if {$jasper_app eq "lint" && $lint_module eq {} &&
    [file exists $target_dir/lint_blackbox.txt]} {
  set blackbox_file $target_dir/lint_blackbox.txt
}
if {[file exists $blackbox_file]} {
  foreach module_name [read_list $blackbox_file $target_dir] {
    if {[file tail $module_name] ne $lint_module} { lappend blackbox_args -bbox_m [file tail \
      $module_name] }
  }
}
# Target can pass more elaborate options, such as a larger array limit to have
# its queues modeled instead of black boxed
set elab_args {}
if {[file exists $target_dir/elab_args.txt]} {
  set elab_args [string trim [read [open $target_dir/elab_args.txt]]]
}
elaborate -top $TOP {*}$blackbox_args {*}$elab_args
# Single module keeps the port names of Chisel and may have no flops
if {$lint_module ne {}} {
  set input_ports [get_design_info -list input -silent]
  set CLOCKS [expr {"clock" in $input_ports ? "clock" : "-none"}]
  set RESETS [expr {"reset" in $input_ports ? "reset" : {}}]
}

# Clocks of separate domains have no fixed ratio, so they are free
if {[llength $CLOCKS] > 1} { clock -none } else { clock $CLOCKS }
if {[llength $RESETS]} {
  reset -expression [join $RESETS " || "]
} else {
  reset -none
}
# Frees the first flop of every synchronizer with a model, so the assume of the
# model drives it
set freed {}
foreach flop [get_design_info -list flop] {
  if {[regexp {^(.*)\.u_skew_(\w+)\.d1(\[.*\])?$} $flop -> instance_path flop_name]} {
    lappend freed $instance_path.$flop_name
  }
}
if {[llength $freed]} { stopat [lsort -unique $freed] }
puts "SKEW [llength [lsort -unique $freed]] synchronizer flops freed"
# Target's setup.tcl can request a reset that may assert again during traffic.
# It is held in the first cycle, which clears the flops, and is free afterwards.
proc free_reset {} {
  global RESETS
  reset -none
  assume -bound 1 -name assume_starts_in_reset [join $RESETS " || "]
}
if {!$rtl_only && [file exists $target_dir/setup.tcl]} {
  source $target_dir/setup.tcl
}

if {[info exists env(VERIF_GUI)]} return

# Each property gets its own engines, so the job count is limited to the free
# processors
set_proofgrid_max_jobs $env(JG_JOBS)

# Assumes of the target still apply, so an X comes from the design, either
# from a flop without a reset or from an X assigned in the RTL. A black box is
# checked in its own target, the wrapper's flops model another domain, and the
# checker isn't part of the design, so none of these is a source. Their flops
# without a reset start at any known value, and those with a reset keep it. Data
# is checked only while its valid is high.
if {$jasper_app eq "xprop"} {
  set_xprop_use_bbox_outputs off
  set top {}
  foreach flop [get_reset_info -x_value -silent] {
    set flop_name [lindex $flop 0]
    if {![string match *.* $flop_name] || [regexp {(^|\.)u_fv\.} $flop_name]} {
      lappend top $flop_name
    }
  }
  puts "XPROP [llength $top] wrapper and checker flops start at any value"
  if {[llength $top]} { abstract -init_value $top }
  # xprop.tcl proves the helpers that the checks of a target need
  if {[file exists $target_dir/xprop.tcl]} { source $target_dir/xprop.tcl }
  # Flops with a synchronous reset are unknown until the first clock edge. A
  # target with such flops names the condition from which its checks start.
  set xprop_precondition {}
  if {[file exists $target_dir/xprop_precond.txt]} {
    set xprop_precondition [lindex [read_list $target_dir/xprop_precond.txt {}] 0]
  }
  check_xprop -create -clocks_and_resets
  check_xprop -create -control {*}[expr {$xprop_precondition ne {} ? \
    [list -precond $xprop_precondition] : {}}]
  # Target may add a precondition to one of these, or more checks
  if {[file exists $target_dir/xprop_checks.tcl]} { source $target_dir/xprop_checks.tcl }
  # Data output's valid is found by name, or named in the target's
  # xprop_valid.txt as an output and the valid that qualifies it
  task -create XP_outputs -source_task <embedded> -copy_assumes \
    -copy_stopats -copy_abstractions all
  set output_ports [get_design_info -list output]
  set named_valids {}
  if {[file exists $target_dir/xprop_valid.txt]} {
    foreach line [read_list $target_dir/xprop_valid.txt {}] {
      dict set named_valids [file tail [lindex $line 0]] [lindex $line 1]
    }
  }
  # xprop_proven.txt has an output and the assert that determines its value for
  # any start value of the flops without a reset, so no X can reach it
  set shown_outputs {}
  if {[file exists $target_dir/xprop_proven.txt]} {
    foreach line [read_list $target_dir/xprop_proven.txt {}] {
      lassign $line output_port assert_name
      if {[lsearch -exact $output_ports $output_port] < 0 ||
          ![llength [get_property_list -task <embedded> \
              -include "type assert name *.$assert_name"]]} {
        puts "ERROR: xprop_proven.txt names $output_port or $assert_name,\
          which isn't there"
        exit 1
      }
      dict set shown_outputs $output_port $assert_name
      puts "XPROP $output_port is shown by $assert_name"
    }
  }
  foreach output_port $output_ports {
    if {[dict exists $shown_outputs $output_port]} { continue }
    set valid_signal {}
    if {[dict exists $named_valids $output_port]} {
      set valid_signal [dict get $named_valids $output_port]
    } else {
      # Longest name with a valid is used, as in a_bits_b_bits_c
      set prefix $output_port
      while {$valid_signal eq {} && [regexp {^(.*)_[^_]*$} $prefix -> prefix]} {
        if {[regexp "^${prefix}_(bits(_.*)?|data)\$" $output_port] &&
            [lsearch -exact $output_ports ${prefix}_valid] >= 0} {
          set valid_signal ${prefix}_valid
        }
      }
    }
    if {$xprop_precondition ne {}} { set valid_signal [expr {$valid_signal ne {} ? \
      "$xprop_precondition && $valid_signal" : $xprop_precondition}] }
    if {$valid_signal ne {}} {
      check_xprop -create -to $output_port -precond $valid_signal -task XP_outputs -no_prefix
    } else {
      check_xprop -create -to $output_port -task XP_outputs -no_prefix
    }
  }
  # VERIF_XPROP_TIME extends the limit for a deep target
  set xprop_time_limit 30m
  if {[info exists env(VERIF_XPROP_TIME)]} {
    set xprop_time_limit $env(VERIF_XPROP_TIME)
  }
  set_prove_time_limit $xprop_time_limit
  # Checks in the log are counted from here, without the proofs of xprop.tcl
  puts "X CHECKS START"

  # One task and one report for each kind of check
  foreach task_name [task -list] {
    if {![string match XP_* $task_name]} continue
    check_xprop -prove -task $task_name
    check_xprop -report -task $task_name -detailed -xsrc_info 0 \
      -file xprop_[string range $task_name 3 end].html -html -force
  }
  exit -force
}
if {$jasper_app eq "lint"} {
  check_superlint -extract
  # lint.tcl proves the bounds that the checks of a target need, and
  # lint_<module>.tcl those of one of its modules
  set helper $target_dir/lint[expr {$lint_module ne {} ? "_$lint_module" : ""}].tcl
  if {[file exists $helper]} { source $helper }
  # Overflow runs first, as dead code in a long timer can use up the time
  if {"<SL_AUTO_FORMAL_OVERFLOW>" in [task -list]} {
    prove -task <SL_AUTO_FORMAL_OVERFLOW> -time_limit 5m
  }
  # Superlint has its own limit, two hours by default. A check still open at the
  # limit is undetermined in the report.
  set lint_time [expr {[info exists env(LINT_TIME)] ? $env(LINT_TIME) : "20m"}]
  check_superlint -prove -time_limit $lint_time
  source $verif_root/formal/flow/lint_waivers.tcl
  check_superlint -report -signoff -file lint.html -html
  check_superlint -report -violation -property -csv -file lint.csv -detailed
  # Every check with the hash of its module and the text of its line, for
  # lint_merge.py
  proc lint_line {location} {
    global lint_source_lines lint_md5
    if {![regexp {^(.*?)\s*:\s*(\d+)\s*$} $location -> file_name line_number]} { return {- - -} }
    if {![info exists lint_source_lines($file_name)]} {
      set file_handle [open $file_name]
      set lint_source_lines($file_name) [split [read $file_handle] "\n"]
      close $file_handle
      set lint_md5($file_name) [lindex [exec md5sum $file_name] 0]
    }
    return [list $lint_md5($file_name) $line_number [lindex $lint_source_lines($file_name) [expr \
      {$line_number - 1}]]]
  }
  set file_handle [open lint_items.txt w]
  foreach property [check_superlint -list -silent] {
    foreach key {status tag module source_location expression} {
      set $key [check_superlint $property -get $key -silent]
    }
    if {[info exists lint_waived($property)]} { set status waived }
    # Message of the parser, such as a black box, has no proof
    if {$status in {{} \{\}}} { set status message }
    set fields {}
    foreach field [concat [list $status $tag $module] \
                 [lint_line $source_location] [list $expression]] {
      lappend fields [string trim [regsub -all {\s+} $field { }]]
    }
    puts $file_handle [join $fields "\t"]
  }
  close $file_handle
  exit -force
}
# Each connection in conn.csv is a path from the output of one block to the
# input of the next, under its condition. The checker of the domain leaves these
# paths to this app.
if {$jasper_app eq "conn"} {
  check_conn -load $target_dir/conn.csv
  check_conn -prove
  check_conn -report -file conn.txt -force
  check_conn -report -file conn.csv -csv -force
  set file_handle [open status.txt w]
  foreach property [check_conn -list assert] {
    puts $file_handle "$property assert [get_status $property]"
  }
  close $file_handle
  exit -force
}
if {$is_reach_run} {
  source $target_dir/cov_reach.tcl
  set cov_time_limit 2h
  if {[info exists env(VERIF_COV_TIME)]} { set cov_time_limit $env(VERIF_COV_TIME) }
  check_cov -measure -type stimuli -time_limit $cov_time_limit -enable_unprocessed
  check_cov -report -html -report_file coverage.html -force
  check_cov -report -type stimuli -report_file cov_stimuli.txt -force
  set file_handle [open cov_reached.txt w]
  foreach status {covered uncovered unreachable unprocessed} {
    foreach item_text [check_cov -list -status $status] {
      set item [dict create {*}$item_text]
      puts $file_handle [join [list $status [dict get $item cover_item_type] \
        [dict get $item module] [dict get $item file]:[dict get $item source_location] \
        [dict get $item description]] " | "]
    }
  }
  close $file_handle
  exit -force
}
# Contradicting assumes would prove anything
if {[llength [get_property_list -include {type assume}]]} {
  set clash [check_assumptions -conflict]
  puts "ASSUMPTIONS $clash"
  if {$clash ni {no_conflict undetermined}} {
    error "the assumes contradict each other, or can't be checked: $clash"
  }
}
if {[file exists $target_dir/prove.tcl]} {
  source $target_dir/prove.tcl
} else {
  prove -all
}

# Task contains only what it was created with. Without -copy_stopats no
# synchronizer captures late in it, so its results don't count. The tool may
# list a flop with its range.
set tasks_without_late {}
set result_tasks {}
foreach {property task_name} [array get result_task] { lappend result_tasks $task_name }
foreach task_name [lsort -unique $result_tasks] {
  set cut_flops {}
  foreach signal [stopat -task $task_name -list] {
    lappend cut_flops $signal [regsub {\[[\d:]+\]$} $signal {}]
  }
  foreach flop $freed {
    if {$flop ni $cut_flops} { lappend tasks_without_late $task_name; break }
  }
}
if {[llength $tasks_without_late]} {
  error "no late captures in the tasks $tasks_without_late, -copy_stopats is missing"
}

# prove.tcl may prove a property in a proof structure or in a separate task, and
# names the task that holds its result in `result_task`
#
# Cover in the target's skew_covers.txt needs a late synchronizer. A coverage
# run leaves the models out, so it may find this cover unreachable.
set skew_only {}
if {$is_coverage_run && [file exists $target_dir/skew_covers.txt]} {
  set skew_only [read_list $target_dir/skew_covers.txt {}]
}
set file_handle [open status.txt w]
foreach property [get_property_list -include {type {assert cover}}] {
  set result_property $property
  if {[info exists result_task($property)]} {
    regsub {^[^:]*::} $property "$result_task($property)::" result_property
  }
  set status [get_status $result_property]
  if {$status eq "unreachable" &&
      [lsearch -exact $skew_only [lindex [split $property .] end]] >= 0} {
    set status skew_only
  }
  # prove.tcl may leave a check to another target of the same block
  if {[info exists checked_by_target($property)]} { set status "elsewhere \
    $checked_by_target($property)" }
  puts $file_handle "$property [get_property_info $property -list type] $status"
}
close $file_handle

# Cover items that can never be reached, or that need no check, are waived in
# cov_waivers.tcl with the reason. Reset branches run only while reset is held,
# so they are excluded from both counts.
if {$is_coverage_run} {
  # Item still open at the limit is reported as unprocessed and counts as a
  # hole. setup.tcl of a target can set another limit, and VERIF_COV_TIME
  # extends it for a deep target.
  if {![info exists cov_time_limit]} { set cov_time_limit 2h }
  if {[info exists env(VERIF_COV_TIME)]} { set cov_time_limit $env(VERIF_COV_TIME) }
  check_cov -measure -type [list stimuli $cov_type] -time_limit $cov_time_limit \
    -enable_unprocessed
  source $verif_root/formal/flow/cov_waive.tcl
  if {[file exists $target_dir/cov_waivers.tcl]} { source $target_dir/cov_waivers.tcl }
  check_cov -report -html -report_file coverage.html -force
  # Code that the tool proves dead can never run, so it is left out of the
  # numbers. A feature that can never work is also reported as dead code, so
  # every run lists all of it and prints the count for each module.
  set excluded_kinds {waived reset deadcode}
  set file_handle [open cov_deadcode.txt w]
  set dead_counts {}
  foreach item_text [check_cov -list -status deadcode -exclude {waived reset}] {
    set item [dict create {*}$item_text]
    dict incr dead_counts [dict get $item module]
    puts $file_handle [join [list [dict get $item cover_item_type] [dict get $item module] \
      [dict get $item file]:[dict get $item source_location] \
      [dict get $item description]] " | "]
  }
  close $file_handle
  dict for {module_name count} $dead_counts { puts "Dead code: $count in $module_name, see \
    cov_deadcode.txt" }
  foreach task_name {stimuli checker} {
    check_cov -report -type $task_name -exclude $excluded_kinds \
      -report_file cov_$task_name.txt -force
  }
  # One line for each hole, to read without the HTML
  set holes [dict create]
  foreach status {uncovered unreachable unprocessed unchecked undetectable} {
    foreach item_text [check_cov -list -status $status -exclude $excluded_kinds] {
      set item [dict create {*}$item_text]
      set k [dict get $item cid]
      if {![dict exists $holes $k]} { dict set holes $k $item }
    }
  }
  # Checks in a separate task count too, if the target names the task
  if {[file exists $target_dir/cov_tasks.txt]} {
    source $verif_root/formal/flow/cov_tasks.tcl
    set holes [cov_close_in_tasks [read_list $target_dir/cov_tasks.txt {}] $holes]
  }
  set file_handle [open cov_holes.txt w]
  dict for {k item} $holes {
    puts $file_handle [join [list [dict get $item stimuli_status] \
      [dict get $item checker_status] [dict get $item cover_item_type] \
      [dict get $item module] [dict get $item file]:[dict get $item source_location] \
      [dict get $item description] [dict get $item expression]] " | "]
  }
  close $file_handle
  # Every item that this run checks, as it can close a hole that another target
  # leaves in a shared module
  set file_handle [open cov_checked.txt w]
  foreach item_text [check_cov -list -status checked -exclude {waived reset}] {
    set item [dict create {*}$item_text]
    puts $file_handle [join [list [dict get $item cover_item_type] [dict get $item module] \
      [dict get $item file]:[dict get $item source_location] \
      [dict get $item description]] " | "]
  }
  close $file_handle
  if {[info exists cov_read_waivers]} {
    foreach reader $cov_read_waivers { puts "WAIVED BUT READ: $reader" }
    error "[llength $cov_read_waivers] items waived as unread have a reader"
  }
  if {[info exists cov_unproven]} {
    foreach reason [lsort -unique $cov_unproven] { puts "WAIVER WITHOUT PROOF: $reason" }
    error "waivers depend on checks that no run has proven"
  }
  if {[info exists cov_stale_waivers]} { error "[llength $cov_stale_waivers] stale waivers" }
}
exit -force
