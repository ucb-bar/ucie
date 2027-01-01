# Searches for deep covers with the inputs restricted to `narrow`. A cover needs
# only one path, so a cover reached with fewer inputs is reached. Covers beyond
# the depth of one search are reached over `steps`, each from the end of the
# previous one. formal.tcl finds each result through `result_task`.
proc reach {name covers narrow limit {steps {}}} {
  global result_task
  set open {}
  foreach p [get_property_list -include [list name $covers type cover]] {
    if {[get_status $p] ne "covered" && ![info exists result_task($p)]} {
      lappend open $p
    }
  }
  if {![llength $open]} { return }
  task -create $name -source_task <embedded> -copy_assumes -copy_stopats \
    -copy $open
  task -set $name
  set i 0
  foreach e $narrow { assume -name assume_${name}_[incr i] $e }
  set from {}
  set i 0
  foreach step $steps {
    set n step_${name}_[incr i]
    cover -name $n $step
    prove -property ${name}::$n {*}$from -engine_mode {Ht} -time_limit $limit
    if {[get_status ${name}::$n] ne "covered"} { break }
    set from [list -from ${name}::$n]
  }
  set there [lmap p $open { regsub {^[^:]*::} $p ${name}:: }]
  prove -property $there {*}$from -engine_mode {Ht B} -time_limit $limit
  # Cover not reached here may still be reached with the inputs free
  foreach p $open q $there {
    if {[get_status $q] eq "covered"} { set result_task($p) $name }
  }
  task -set <embedded>
}
