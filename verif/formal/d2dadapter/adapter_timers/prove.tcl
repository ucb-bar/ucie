# Facts on the counters prove the rules at the full length. No run covers 16
# ms, so the covers after its end start two clocks before it. The count
# increases by one in each clock of LinkError, so every long enough stay reaches
# that state.
set error_ends [get_property_list -include \
  {type cover name *assert_adapter_timers_linkerror_*:precondition1}]
if {[llength $error_ends] != 3} { error "the covers of LinkError's end moved" }
set facts [get_property_list -include {type assert name *u_inv.*}]
prove -all -time_limit 2m
# Late start depends on these facts, so all have to be proven
foreach p $facts {
  if {[get_status $p] ne "proven"} { error "$p isn't proven" }
}

task -create late -source_task <embedded> -copy_assumes \
  -copy [concat $error_ends $facts]
foreach p $error_ends {
  cover -disable $p
  set result_task($p) late
}
abstract -init_value -task late {state.stateReg state.linkErrorCount
  u_fv.stayed}
foreach p $facts {
  assume -from_assert [string map {<embedded>:: late::} $p]
}
assume -bound 1 -name late::assume_adapter_timers_late_start \
  {u_fv.in_error && u_fv.stayed == u_fv.LINKERROR_CYCLES - 2}
prove -task late -time_limit 5m
# 1 us is 800 clocks, which a run can still reach
prove -task <embedded> -time_limit 20m
