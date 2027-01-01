# RESET, the TRAINERROR handshake and the local recalibration reqs compare their
# time with a free 24 bit setting, which no engine reaches by counting. The
# counts of the checker are therefore tied to the design timers first.
set ck {@(posedge clk) disable iff (rst)}
assert -name h_te "$ck
  ltsm.waitTrainErrorResp && ltsm.currentState != 4'h7 |->
    ltsm.timeoutCounter == u_fv.te_cycles_since_req_sent ||
    ltsm.timeoutCounter + 1 == u_fv.te_cycles_since_req_sent"
assert -name h_reset "$ck
  ltsm.currentState == 4'h0 && !ltsm.resetMinWait |->
    ltsm.timeoutCounter == u_fv.cycles_in_reset && !u_fv.min_reset_time_met"
assert -name h_recal "$ck
  (u_fv.recal_init_req_pending || u_fv.recal_done_req_pending) &&\
    !u_fv.recal_link_gone |->
    ltsm.runtimeRecalRequester.patternWait == u_fv.recal_cycles_since_req_sent"
prove -property {<embedded>::h_te <embedded>::h_reset <embedded>::h_recal} \
  -time_limit 10m
# Spacing of reader requests follows from the clients one at a time, so
# those assertions wait until the rest is proven. The steps are each client's
# own wait, then that at most one client has a pending response to the remote
# die, then that a client with a pending response that has not requested yet
# leaves both messages counted, regardless of the preceding client. The held
# request settings follow from the same steps, and a client window lies within
# the window that the crossing has open, as does its done. The assertions on the
# Lane codes, on the source of a width, on stability and on the retries wait for
# their own steps, as do those on how long RAW mode lasts.
set late {assert_link_training_(reader_(windows_spaced|}
append late {lane_settings_held|request_held|done_only_in_window)|}
append late {width_source_reported|rate_width_held_while_rdi_active|}
append late {rx_lane_map_moves_while_gated|lane_codes_fit_link|}
append late {no_data_packet_on_up_link|retry_(after_failed_training|}
append late {stops_at_limit|last_failure_reported|}
append late {earlier_failures_unreported|tries_bounded))$}
append late {|assert_sideband_shut_(reaches_raw_mode|ends_eventually|}
append late {remote_req_answered|reset_lasts_minimum)$}
append late {|assert_sideband_shut_(raw_for_whole_reset|}
append late {raw_long_after_reset|raw_lasts_minimum)$}
set all [get_property_list -include {type {assert cover}}]
set owes {}
foreach {client sender} {0 9 1 1 2 3 3 4 4 6} {
  set ask u_fv.g_pr_ask\[$sender\].u_ask
  assert -name h_pr_wait_$client "$ck $ask.valid_q |-> u_fv.reader_req_waiting"
  assert -name h_pr_asked_$client "$ck
    $ask.valid_q || $ask.resp_pending && $ask.window_granted |-> $ask.window_requested"
  assert -name h_pr_owe_$client "$ck $ask.resp_pending |-> u_fv.arming_resp_pending"
  assert -name h_pr_free_$client "$ck
    $ask.resp_pending && !$ask.window_requested |-> u_fv.spacing_req_received_seen"
  set c u_fv.g_pr_client\[$client\].u_prc
  assert -name h_pr_open_$client "$ck $c.window_open |->
    u_fv.reader_window_open && u_fv.reader_done_seen == $c.done_seen"
  lappend owes $ask.resp_pending
}
assert -name h_pr_owe_one "$ck \$onehot0({[join $owes ,]})"
assert -name h_pr_owe_sent "$ck !u_fv.arming_resp_pending |->\
  u_fv.spacing_resp_sent_seen"
prove -property [lsearch -all -inline -not -regexp $all $late] \
  -with_proven -time_limit 40m
foreach step {h_pr_(wait|asked|open)_ h_pr_owe_ h_pr_free_} {
  prove -property [lsearch -all -inline -regexp \
    [get_property_list -include {type assert}] $step] \
    -with_proven -time_limit 20m
}
# Lanes of a code depend on the x8 setting, which is available by MBTRAIN.
# With that the assertion on the source of a width follows in one step.
assert -name h_asked_known "$ck
  u_fv.ltsm_state inside {u_fv.LT_MBTRAIN, u_fv.LT_LINKINIT, u_fv.LT_ACTIVE,
    u_fv.LT_PHYRETRAIN} |-> ltsm.negotiatedSettingsValid"
foreach step {h_asked_known$ assert_link_training_width_source_reported$} {
  prove -property [lsearch -all -inline -regexp \
    [get_property_list -include {type assert}] $step] \
    -with_proven -time_limit 20m
}
# RDI is Active only on a trained Link, or on one that TRAINERROR is about to
# end. Rate and width do not change in any of these states.
assert -name h_hold_retrain "$ck
  u_fv.rdi_plStateSts == u_fv.STATUS_RETRAIN &&\
    u_fv.linkinit_seen_in_retrain |->
    u_fv.ltsm_state inside {u_fv.LT_LINKINIT, u_fv.LT_TRAINERROR,\
    u_fv.LT_RESET}"
assert -name h_hold_reset "$ck
  u_fv.rdi_plStateSts == u_fv.STATUS_RESET && u_fv.linkinit_seen_since_down |->
    u_fv.ltsm_state inside {u_fv.LT_LINKINIT, u_fv.LT_TRAINERROR,\
    u_fv.LT_RESET}"
assert -name h_hold_active "$ck
  u_fv.rdi_plStateSts inside {u_fv.STATUS_ACTIVE, u_fv.STATUS_PMNAK} |->
    u_fv.ltsm_state inside {u_fv.LT_LINKINIT, u_fv.LT_ACTIVE,\
    u_fv.LT_TRAINERROR}"
# Link that has ended while RDI is down must train again. The rate is
# requested in SPEEDIDLE, and only a training that has not been given up reaches
# LINKINIT.
set down {u_fv.STATUS_LINKRESET, u_fv.STATUS_DISABLED, u_fv.STATUS_LINKERROR}
set down "u_fv.link_gone_in_down_seen && u_fv.rdi_plStateSts inside {$down}"
assert -name h_hold_gone "$ck
  $down |-> u_fv.ltsm_state inside {u_fv.LT_RESET, u_fv.LT_TRAINERROR}"
assert -name h_hold_new "$ck
  u_fv.ltsm_state inside {u_fv.LT_SBINIT, u_fv.LT_MBINIT} || $down |->
    !u_fv.linkinit_seen_since_down"
set rate "ltsm.rateRequester.asked &&
  ltsm.rateRequester.rate == ltsm.rateRequester.wanted"
assert -name h_hold_trained "$ck
  u_fv.ltsm_state == u_fv.LT_MBTRAIN && !u_fv.u_mbtrain.abandoned &&
  u_fv.mbtrain_state >= u_fv.MBTRAIN_TXSELFCAL |-> $rate"
assert -name h_hold_enter "$ck
  u_fv.ltsm_state == u_fv.LT_LINKINIT &&\
    u_fv.ltsm_state_q == u_fv.LT_MBTRAIN |->
    \$past(!u_fv.training_given_up && u_fv.mbtrain_state >=\
    u_fv.MBTRAIN_TXSELFCAL)"
assert -name h_hold_rate "$ck
  u_fv.rdi_plStateSts inside {u_fv.STATUS_ACTIVE, u_fv.STATUS_PMNAK} ||
  u_fv.ltsm_state inside {u_fv.LT_LINKINIT, u_fv.LT_ACTIVE} ||
  u_fv.ltsm_state == u_fv.LT_TRAINERROR && (u_fv.linkinit_seen_in_retrain ||
    u_fv.linkinit_seen_since_down && u_fv.rdi_plStateSts ==\
    u_fv.STATUS_RESET) |-> $rate"
foreach step {{assert_link_training_rdi_down_until_trained$}
    {h_hold_(retrain|reset)$}
    h_hold_active$
    h_hold_gone$ h_hold_new$ h_hold_trained$ h_hold_enter$ h_hold_rate$
    assert_link_training_rate_width_held_while_rdi_active$} {
  prove -property [lsearch -all -inline -regexp \
    [get_property_list -include {type assert}] $step] \
    -with_proven -time_limit 20m
}
# Receive gate can be open only in ACTIVE and while TRAINERROR takes over
# from ACTIVE. No reader request or lane map change occurs there, because no
# engine is in use when LINKINIT starts. MBTRAIN hands over with no engine in
# use, and no handover follows a training that was given up.
assert -name h_rx_state "$ck
  !(u_fv.ltsm_state inside {u_fv.LT_ACTIVE, u_fv.LT_TRAINERROR}) |->\
    u_fv.rx_gate_shut"
assert -name h_rx_leaves "$ck
  \$past(u_fv.ltsm_state) == u_fv.LT_TRAINERROR &&\
    u_fv.ltsm_state != u_fv.LT_TRAINERROR |->
    u_fv.rx_gate_shut_q"
assert -name h_rx_map "$ck !u_fv.rx_gate_shut |->
  \$stable(u_fv.remoteTxFunctionalLanes) && \$stable(u_fv.negotiatedBy8)"
assert -name h_rx_req "$ck
  u_fv.reader_users == '0 |-> !u_fv.patternReaderIo_req_valid"
assert -name h_rx_live "$ck
  u_fv.ltsm_state == u_fv.LT_LINKINIT &&\
    \$past(u_fv.ltsm_state) != u_fv.LT_LINKINIT |->
    !\$past(u_fv.training_given_up)"
set up "u_fv.ltsm_state inside {u_fv.LT_LINKINIT, u_fv.LT_ACTIVE}"
foreach {i k} {4 2 6 3} {
  set busy u_fv.g_d2c_req\[$i\].u_quiet.requester_test_active
  assert -name h_rx_same_$i "$ck $busy |-> u_fv.u_mbtrain.requester_tests_active\[$k\]"
  assert -name h_rx_rest_$i "$ck $up |-> !$busy"
}
assert -name h_rx_rest_3 "$ck $up |-> !u_fv.d2c_using\[3\]"
assert -name h_rx_users "$ck !u_fv.rx_gate_shut |-> u_fv.reader_users == '0"
foreach step {h_rx_(state|leaves|map|req|live|same_.)$ h_rx_rest_ h_rx_users$} {
  prove -property [lsearch -all -inline -regexp \
    [get_property_list -include {type assert}] $step] \
    -with_proven -time_limit 20m
}
# No local message carries data while the Link is up. Only the engines send
# data, and MBINIT and MBTRAIN hand over with no engine in use.
set linked "u_fv.ltsm_state inside {u_fv.LT_LINKINIT, u_fv.LT_ACTIVE,
  u_fv.LT_PHYRETRAIN}"
foreach {i k} {0 0 2 1 4 2 6 3} {
  set busy u_fv.g_d2c_req\[$i\].u_quiet.requester_test_active
  set whose u_fv.u_mbtrain.requester_tests_active\[$k\]
  if {$i == 0} { append whose " || u_fv.u_mbinit.requester_test_active" }
  assert -name h_up_same_$i "$ck $busy |-> $whose"
  assert -name h_up_rest_$i "$ck $linked |-> !$busy"
}
assert -name h_up_live "$ck
  $linked && \$past(u_fv.ltsm_state) == u_fv.LT_MBTRAIN |->
    !\$past(u_fv.training_given_up || u_fv.mbtrain_given_up)"
assert -name h_up_first "$ck
  u_fv.ltsm_state == u_fv.LT_MBTRAIN && u_fv.g_d2c_req\[0\].u_quiet.requester_test_active |->
    u_fv.u_mbtrain.requester_tests_active\[0\]"
foreach step {h_up_(same_.|live|first)$ h_up_rest_
    assert_link_training_no_data_packet_on_up_link$} {
  prove -property [lsearch -all -inline -regexp \
    [get_property_list -include {type assert}] $step] \
    -with_proven -time_limit 20m
}
# Code changes only when an active state machine writes it. The assertion on
# codes therefore follows from the writes, and from full width before the
# settings are available.
set by8 ltsm.negotiatedUcieSx8
set known ltsm.negotiatedSettingsValid
proc h_fits {code} {
  global by8
  return "($by8 ? $code inside {3'b000, 3'b001, 3'b011, 3'b100, 3'b101} :
    $code inside {3'b000, 3'b001, 3'b010, 3'b011})"
}
assert -name h_code_known "$ck u_fv.ltsm_state == u_fv.LT_MBTRAIN |-> $known"
assert -name h_code_by8 "$ck
  u_fv.ltsm_state == u_fv.LT_MBTRAIN |-> u_fv.mbtrain_by8 == $by8"
assert -name h_code_start "$ck
  ltsm.linkInitWidthCode inside {3'b001, 3'b011}"
foreach {side bits} {local tx remote rx} {
  set code u_fv.${side}TxFunctionalLanes
  set valid u_fv.widthWrite_${bits}Valid
  set new u_fv.widthWrite_${bits}Code
  assert -name h_code_full_$side "$ck $known || $code == 3'b011"
  assert -name h_code_write_$side "$ck
    $valid && u_fv.ltsm_state != u_fv.LT_MBINIT |-> [h_fits $new]"
  assert -name h_code_apply_$side "$ck
    $valid && u_fv.ltsm_state == u_fv.LT_MBINIT |=> [h_fits $code]"
  assert -name h_code_own_$side "$ck [h_fits $code]"
}
foreach step {h_code_(known|by8|start|full_.*)$ h_code_(write|apply)_
    h_code_own_} {
  prove -property [lsearch -all -inline -regexp \
    [get_property_list -include {type assert}] $step] \
    -with_proven -time_limit 20m
}
# RAW mode lasts for the whole RESET. The timer of the design ends RESET at a
# setting to which no engine can count, so the checker's count is tied to that
# timer and to the clock in which RESET starts. Each step holds from one clock
# to the next.
assert -name h_raw_most "$ck
  u_shut.reset_cycles <= u_shut.RAW_LASTS &&
  u_shut.raw_cycles <= u_shut.RAW_LASTS"
assert -name h_raw_starts "$ck
  u_shut.sideband_reset |-> u_shut.in_reset && !u_shut.was_in_reset"
assert -name h_raw_first "$ck
  u_shut.in_reset && !u_shut.was_in_reset |->
    u_shut.reset_cycles == '0 && !ltsm.resetMinWait"
assert -name h_raw_timer "$ck
  u_shut.in_reset |-> ltsm.resetMinWait ||
    u_shut.reset_cycles == u_shut.RAW_LASTS ||
    ltsm.timeoutCounter <= u_shut.reset_cycles"
assert -name h_raw_waited "$ck
  u_shut.in_reset && ltsm.resetMinWait && u_shut.min_was_long |->
    u_shut.reset_cycles == u_shut.RAW_LASTS"
foreach step {h_raw_most$ h_raw_starts$ h_raw_first$ h_raw_timer$
    h_raw_waited$ assert_sideband_shut_raw_for_whole_reset$
    assert_sideband_shut_reset_lasts_minimum$
    assert_sideband_shut_raw_long_after_reset$ assert_sideband_shut_raw_lasts_minimum$} {
  set step [lsearch -all -inline -regexp \
    [get_property_list -include {type assert}] $step]
  prove -sst 2 -property $step -with_proven -time_limit 5m
  prove -property $step -with_proven -time_limit 5m
}
# These two state that an event eventually occurs, and their proofs need all
# properties above
prove -property [lsearch -all -inline -regexp $all \
  {assert_sideband_shut_(ends_eventually|remote_req_answered)$}] -with_proven -time_limit 20m
# Closed sideband reaches RAW mode through a chain of the rules before it. The
# last rule is therefore proven from those rules alone, with the design cut
# away.
set into_raw [lsearch -inline -regexp $all {assert_sideband_shut_reaches_raw_mode$}]
set chain {}
set missing {}
foreach rule {open_in_link_error only_in_free_train_error
    raw_mode_after_all_sent ends_eventually remote_req_answered one_answer_enough
    in_train_error_until_raw closes_without_req rdi_stays_down
    reopens_only_for_cause} {
  set p [lsearch -inline -regexp $all "assert_sideband_shut_$rule\$"]
  if {[get_status $p] ne "proven"} { lappend missing $p }
  lappend chain $p
}
if {[llength $missing]} { error "open, but needed for the chain: $missing" }
task -create comes_raw -source_task <embedded> -copy_assumes -copy_stopats \
  -copy [concat $into_raw $chain]
foreach p $chain {
  assume -from_assert [regsub {^[^:]*::} $p comes_raw::]
}
stopat -task comes_raw ltsm
set result_task($into_raw) comes_raw
prove -property [regsub {^[^:]*::} $into_raw comes_raw::] -time_limit 20m
task -set <embedded>
# Message is eventually sent because only a bounded number of other messages
# precede it. The assertions that state this are therefore proven from those
# bounds alone, with the design cut away.
assert -name h_te_offers "$ck
  u_fv.te_send_req && u_fv.ltsm_state != u_fv.LT_TRAINERROR |->
    !u_fv.sbCtrlIo_freezeAcceptingPackets &&
    (u_fv.te_req_accepted_seen || u_fv.arbiter_valid\[8\])"
assert -name h_te_over "$ck
  u_fv.te_send_req && u_fv.ltsm_state == u_fv.LT_TRAINERROR |=>\
    !u_fv.te_send_req"
set turns {assert_link_training_(sender_gets_turn|}
append turns {waiting_sender_drives_tx|te_req_sent_once)$}
set known [concat <embedded>::h_te_offers <embedded>::h_te_over \
  [lsearch -all -inline -regexp $all $turns]]
prove -property $known -time_limit 20m
foreach p $known {
  if {[get_status $p] ne "proven"} { error "$p is open" }
}
set sent {assert_link_training_(waiting_message_sent|te_req_leaves|}
append sent {te_timer_starts)$}
set leaves [lsearch -all -inline -regexp $all $sent]
set fair [concat \
  [get_property_list -include \
    {name *assume_link_training_sideband_tx_accepts_eventually type assume}] \
  [get_property_list -include \
    {name *assume_link_training_sideband_word_leaves type assume}] \
  [get_property_list -include {name *u_tx_count.* type assume}]]
task -create leaves -source_task <embedded> -copy_stopats \
  -copy [concat $leaves $known $fair]
foreach p $known {
  assume -from_assert [regsub {^[^:]*::} $p leaves::]
}
stopat -task leaves ltsm
foreach p $leaves { set result_task($p) leaves }
prove -property [lmap p $leaves {regsub {^[^:]*::} $p leaves::}] \
  -time_limit 20m
# Assertions on the retry count follow after all assertions that do not
# depend on the count
source $verif_root/formal/logphy/linktraining/link_training_sm/retry_count.tcl
set all [lsearch -all -inline -not -regexp $all \
  "$sent|assert_sideband_shut_reaches_raw_mode\$"]
prove -property $all -with_proven -time_limit 40m
