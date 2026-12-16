# Loads one target's RTL and checkers, proves everything and writes one line per
# property to status.txt. run_formal.sh sets up the environment.

set root $env(VERIF_ROOT)
set elab $env(VERIF_ELAB)
# Targets sit in layer folders, so find this one by name. Only a target folder
# has an sva.f.
set tdir {}
set found [exec find $root/formal -type d -name $env(VERIF_TARGET)]
foreach d [split $found "\n"] {
  if {[file exists $d/sva.f]} { lappend tdir $d }
}
if {[llength $tdir] != 1} {
  error "target $env(VERIF_TARGET) found [llength $tdir] times under formal"
}
set tdir [lindex $tdir 0]
source $elab/target.tcl

# Filelist entries are relative to dir, which for the RTL is the list's own
# folder
proc read_list {path dir} {
  set files {}
  set fh [open $path]
  foreach line [split [read $fh] "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match "#*" $line]} continue
    lappend files [file join $dir $line]
  }
  close $fh
  return $files
}

analyze -sv12 $elab/verif_cfg_pkg.sv
analyze -sv12 {*}[read_list $elab/rtl/filelist.f $elab/rtl]
# sva.f lists the checker and the shared interfaces, all relative to formal
analyze -sv12 {*}[read_list $tdir/sva.f $root/formal]
# Any synchronizer may land a bit a cycle late, as in silicon. The binds come
# from the RTL, so a new Sync3 needs no change here.
exec python3 $root/formal/flow/sync3_skew.py $elab/rtl sync3_skew.sv \
  > sync3_skew.txt
analyze -sv12 $root/formal/flow/Sync3Skew_model.sv sync3_skew.sv

# A target can leave modules out. Their outputs are then free, and the checker
# assumes what they owe.
set bbox {}
if {[file exists $tdir/blackbox.txt]} {
  foreach m [read_list $tdir/blackbox.txt $tdir] {
    lappend bbox -bbox_m [file tail $m]
  }
}
elaborate -top $TOP {*}$bbox

# Clocks of separate domains have no fixed ratio, so they run free
if {[llength $CLOCKS] > 1} { clock -none } else { clock $CLOCKS }
reset -expression [join $RESETS " || "]
# Cut loose the first flop of every synchronizer with a model, so the model's
# assume drives it
set freed {}
foreach f [get_design_info -list flop] {
  if {[regexp {^(.*)\.u_skew_(\w+)\.d1(\[.*\])?$} $f -> path q]} {
    lappend freed $path.$q
  }
}
if {[llength $freed]} { stopat [lsort -unique $freed] }
puts "SKEW [llength [lsort -unique $freed]] synchronizer flops freed"
if {[file exists $tdir/setup.tcl]} { source $tdir/setup.tcl }

if {[info exists env(VERIF_GUI)]} return

# Each property gets its own engines, so keep the job count near what the
# machine can spare
set_proofgrid_max_jobs $env(JG_JOBS)
if {[file exists $tdir/prove.tcl]} {
  source $tdir/prove.tcl
} else {
  prove -all
}

set fh [open status.txt w]
foreach p [get_property_list -include {type {assert cover}}] {
  puts $fh "$p [get_property_info $p -list type] [get_status $p]"
}
close $fh
exit -force
