# Reaches a cover in steps, each from the end of the previous one, for covers
# too deep for one search. The steps together form one trace from reset, so a
# cover reached this way is reached. A step that isn't found ends the walk and
# fails the run.
proc walk {name steps goals limit} {
  set from {}
  set i 0
  foreach step $steps {
    set n ${name}_[incr i]
    cover -name $n $step
    prove -property $n {*}$from -engine_mode {Ht Hp B AM} -time_limit $limit
    if {[get_status $n] ne "covered"} { return }
    set from [list -from $n]
  }
  # Cover that only another task has searched is unprocessed in this task
  set open {}
  foreach p [get_property_list -include [list name $goals type cover]] {
    if {[get_status $p] in {undetermined unprocessed}} { lappend open $p }
  }
  if {![llength $open]} { return }
  prove -property $open {*}$from -engine_mode {Ht Hp B AM} -time_limit $limit
}
