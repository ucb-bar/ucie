# Invariants that the retry assertions need, for a count of any width. h_reset
# must already be proven. The count of the checker and its retry amount are the
# design's own values. No engine finds the relation between the two at ten bits,
# so the relation is proven in small steps. The first steps relate the triggers
# of the two, and the states in which a training can run.
set retry_steps {}
proc retry_step {name body} {
  global ck retry_steps
  assert -name h_retry_$name "$ck $body"
  lappend retry_steps <embedded>::h_retry_$name
}
proc retry_prove {} {
  global retry_steps
  prove -property $retry_steps -with_proven -time_limit 10m
  foreach p $retry_steps {
    if {[get_status $p] ne "proven"} { error "$p isn't proven" }
  }
  set retry_steps {}
}
set runs_in {u_fv.LT_RESET, u_fv.LT_SBINIT, u_fv.LT_MBINIT, u_fv.LT_MBTRAIN,
  u_fv.LT_LINKINIT, u_fv.LT_PHYRETRAIN, u_fv.LT_TRAINERROR}
retry_step start {ltsm.swTriggerTraining && !ltsm.startTaken |->
  swStartLinkTraining && !u_fv.start_taken}
retry_step adapter {ltsm.rdiTriggerTraining |-> u_fv.adapter_trigger_pending}
retry_step remote {ltsm.remoteTriggerTraining |-> u_fv.remote_trigger_seen}
retry_step kept {u_fv.trigger_held_in_reset |->
  u_fv.ltsm_state == u_fv.LT_RESET || u_fv.ltsm_state_q == u_fv.LT_RESET}
retry_step active "ltsm.trainingEpisodeActive |->\
  u_fv.ltsm_state inside {$runs_in}"
retry_step until "u_fv.training_episode_active |->\
  u_fv.ltsm_state inside {$runs_in} ||
  u_fv.ltsm_state == u_fv.LT_ACTIVE && u_fv.state_changed"
retry_step down {u_fv.rdi_down && u_fv.rdi_down_q |->
  !u_fv.training_episode_active && !ltsm.trainingEpisodeActive}
retry_step interop {mbinit_interop_fail |-> u_fv.ltsm_state != u_fv.LT_RESET &&
  !(ltsm.interopFailPrev && ltsm.trainingEpisodeActive)}
# Pending trigger has cleared the count of attempts
retry_step unused {u_fv.trigger_pending && !u_fv.training_trigger |-> \
  u_fv.reset_exit_count == 0}
retry_prove
# Each step of the design count then matches a step of the checker count. A
# training begins with a trigger and a count of 0.
retry_step begins {ltsm.trainingEpisodeActive && \
  !u_fv.training_episode_active |->
  (u_fv.ltsm_state == u_fv.LT_RESET || u_fv.reset_exit) && \
  u_fv.trigger_pending &&
  ltsm.trainingRetryCounter == 0}
retry_step first {!u_fv.training_episode_active && u_fv.retry_amount_stable &&
  ltsm.trainingEpisodeActive |-> ltsm.retryAmtMax == u_fv.retry_amount_q}
retry_step exit {u_fv.reset_exit && !u_fv.rdi_down |->
  ltsm.trainingEpisodeActive}
# Training continues until the last failure
set over {(u_fv.ltsm_state == u_fv.LT_ACTIVE || u_fv.rdi_down ||
  u_fv.mbinit_interop_fail)}
retry_step on "u_fv.training_episode_active && u_fv.retry_amount_stable &&\
  !$over &&
  !u_fv.training_run_failed |-> ltsm.trainingEpisodeActive"
retry_step last "u_fv.training_run_failed && u_fv.retry_amount_stable &&\
  !$over |->
  ltsm.trainingEpisodeActive == (u_fv.training_run_count !=\
  {1'b0, u_fv.retry_amount_q} + 1)"
# Design counts every failure except the last
retry_step bound {ltsm.trainingEpisodeActive |->
  ltsm.trainingRetryCounter <= ltsm.retryAmtMax &&
  (u_fv.ltsm_state != u_fv.LT_TRAINERROR ||
   ltsm.trainingRetryCounter != ltsm.retryAmtMax)}
set step {{1'b0, ltsm.trainingRetryCounter} +
  (u_fv.ltsm_state != u_fv.LT_RESET && !u_fv.reset_exit)}
retry_step count "u_fv.training_episode_active && u_fv.retry_amount_stable &&
  ltsm.trainingEpisodeActive |->
    ltsm.retryAmtMax == u_fv.retry_amount_q && u_fv.training_run_count == $step"
retry_step reset_exit_count "ltsm.trainingEpisodeActive |->\
  u_fv.reset_exit_count <= $step"
retry_prove
retry_step ours {u_fv.locally_requested && ltsm.trainingEpisodeActive &&
  u_fv.training_episode_active |-> ltsm.currentEpisodeIsLocal || \
  ltsm.rdiTriggerTraining}
retry_prove
# Next training begins as soon as the design observes the same conditions as
# the checker
retry_step ready {u_fv.ltsm_state == u_fv.LT_RESET && u_fv.min_reset_time_met &&
  u_fv.locked_at_requested_rate && u_fv.rx_clock_returned |->
    ltsm.resetMinWait && ltsm.rateLocked && ltsm.rxClkReturned}
retry_prove
