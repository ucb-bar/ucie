# Retry assertions, with a count as wide as the count of the chip
set ck {@(posedge clk) disable iff (rst)}
# RESET compares its time with a free 24 bit setting, so the checker count is
# tied to the design timer
assert -name h_reset "$ck
  ltsm.currentState == 4'h0 && !ltsm.resetMinWait |->
    ltsm.timeoutCounter == u_fv.cycles_in_reset && !u_fv.min_reset_time_met"
prove -property <embedded>::h_reset -time_limit 10m
if {[get_status <embedded>::h_reset] ne "proven"} { error "h_reset is open" }
source $verif_root/formal/logphy/linktraining/link_training_sm/retry_count.tcl
set mine [get_property_list -include \
  {name {*h_reset *h_retry_* *_link_training_retry*} type {assert cover}}]
set facts [get_property_list -include {name *h_retry_* type assert}]
# All other assertions are proven with a two-bit count
foreach p [get_property_list -include {type {assert cover}}] {
  if {$p in $mine} continue
  set checked_by_target($p) link_training_sm
  if {[get_property_info $p -list type] eq "assert"} { assert -disable $p } \
  else { cover -disable $p }
}

# No run passes through 1023 failures, so the last retry is shown with a design
# count that may advance by an arbitrary step on a failure. Each failure
# advances the design count and the two checker counts by the same amount, so
# one step represents many consecutive failures.
set last [get_property_list -include \
  {name {*cover_link_training_retry_all_used
    *cover_link_training_retry_tries_at_bound} type cover}]
task -create late -source_task <embedded> -copy_stopats \
  -copy [concat $last $facts [get_property_list -include {type assume}]]
foreach p $facts {
  assume -from_assert [string map {<embedded>:: late::} $p]
}
stopat -task late {ltsm.trainingRetryCounter u_fv.training_run_count \
  u_fv.reset_exit_count}
assume -bound 1 -name late::assume_late_starts \
  {ltsm.trainingRetryCounter == 0 && u_fv.training_run_count == 0 && \
  u_fv.reset_exit_count == 0}
assume -name late::assume_late_count {@(posedge clk) ##1
  ltsm.trainingRetryCounter inside {$past(ltsm.trainingRetryCounter), 0} ||
  $past(ltsm.retryCounterEn) &&
    ltsm.trainingRetryCounter > $past(ltsm.trainingRetryCounter)}
set more {(ltsm.trainingRetryCounter > $past(ltsm.trainingRetryCounter) ?
  ltsm.trainingRetryCounter - $past(ltsm.trainingRetryCounter) - 1 : 0)}
assume -name late::assume_late_runs "@(posedge clk) ##1\
  u_fv.training_run_count == $more +
  (!\$past(u_fv.reset_exit) ? \$past(u_fv.training_run_count) :
   \$past(u_fv.training_episode_active) ? \$past(u_fv.training_run_count) + 1\
     : 1)"
assume -name late::assume_late_tries "@(posedge clk) ##1\
  u_fv.reset_exit_count == $more +
  (\$past(u_fv.training_trigger) ? 0 : \$past(u_fv.reset_exit_count) +\
    \$past(u_fv.reset_exit))"
prove -task late -time_limit 10m
foreach p $last {
  cover -disable $p
  set result_task($p) late
}
set rest {}
foreach p $mine {
  if {$p ni $last} { lappend rest $p }
}
prove -property $rest -with_proven -time_limit 40m
