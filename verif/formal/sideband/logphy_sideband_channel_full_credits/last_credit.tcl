# With no credit left, one is returned to the Adapter. The two guarantees hold
# from here on, in these tasks only. The steps depend on what is proven above.
proc keep_promises {task} {
  global own_stage
  set promises [get_property_list -task $task -include {type assume}]
  assume -enable [lsearch -all -inline -regexp $promises \
    "$own_stage.*assume_last_credit"]
  # Adapter's return of credits depends on this very rule
  foreach p [lsearch -all -inline -regexp $promises \
    {assume_sideband_channel_adapter_eventually_returns_credits$}] {
    assume -disable $p
  }
}
set last [lsearch -all -inline -regexp \
  [get_property_list -include {type assert}] $own_stage]
if {$session ne "covers"} {
  set goal [lsearch -inline $last *.assert_last_credit_eventually_returned]
  set steps [lsearch -all -inline -not -exact $last $goal]
  cut_task last $steps [lsearch -all -inline -not -regexp $asserts \
    {_eventually_|inv_progress_|inv_live_}] {}
  task -set last
  keep_promises last
  prove -property [lmap p $steps {in_task last $p}] -time_limit 30s
  # Each one that is proven helps the next
  foreach p $steps {
    set result_task($p) last
    set q [in_task last $p]
    if {![is_proven $p]} {
      prove -sst 2 -property $q -time_limit 2m
      prove -property $q -time_limit 1m
    }
    if {[is_proven $p]} { assert -set_helper $q }
  }
  task -set <embedded>

  # Rule follows from the steps with the design cut out
  cut_task last_returns [list $goal] [lsearch -all -inline -not -regexp $steps \
    {no_local_request_pending$|return_only_for_spent_credit$}] dut \
    [join {
      {assume_(link_serializer_input_ready_eventually}
      {last_credit_closed_sideband_eventually_ends}
      {sideband_channel_(tracking_choices_stable|starts_in_reset))$}
    } |]
  task -set last_returns
  keep_promises last_returns
  set result_task($goal) last_returns
  prove -property [in_task last_returns $goal] -time_limit 5m
  task -set <embedded>
  set last_open {}
  foreach p $last { if {![is_proven $p]} { lappend last_open $p } }
  puts "LEANS [llength $last_open] of [llength $last] asserts open $last_open"
}

if {$session ne "asserts"} {
  # Adapter spends all its credits while the inputs are calm and its clocks
  # start in time, as the rule itself requires
  set covers [lsearch -all -inline -regexp \
    [get_property_list -include {type cover}] $own_stage]
  set led [lead last_covers {cover_last_credit_|u_last\..*:precondition} \
    "u_fv.link_traffic_bounded && !u_fv.tx_hold_unbounded &&
     !u_fv.remote_exceeds_request_limit && !u_fv.stall_ends_response &&
     !u_fv.next_ltsm_message_is_response && u_fv.adapter_keeps_credits &&
     !layer_in_valid && (u_fv.u_lp_cfg_bus.credits == '0 ||
       !linkReset && !u_fv.deserializer_valid && !u_fv.lp_cfg_bad_parity &&
       (link_ctrl_txMode ?
         !link_ctrl_freezeAcceptingPackets && !rdi_txHold &&
           (!u_fv.lp_cfg_first_phase || u_fv.lp_cfg_opcode == 5'b10010) :
         !rdi_in_valid))"]
  # Found with the two guarantees enabled, so they don't rule these states out.
  # The precondition of a disabled one can't be requested either.
  assume -enable [lsearch -all -inline -regexp \
    [get_property_list -task last_covers -include {type assume}] $own_stage]
  # Each point lies after a complete packet, as a half received packet may have
  # no end that the inputs above allow
  set ways [to_first_link s]
  for {set sixteenth 15} {$sixteenth >= 0} {incr sixteenth -1} {
    lappend ways s_$sixteenth "link_ctrl_txMode && !urRegAccess &&
      !rdi_in_valid && !u_fv.lp_cfg_packet_open &&
      u_fv.u_lp_cfg_bus.credits == verif_cfg_pkg::CREDITS * $sixteenth / 16"
  }
  lappend ways s_waits {u_fv.adapter_tx_allowed && u_fv.u_last.waits &&
    !rdi_in_valid && !u_fv.lp_cfg_packet_open}
  set waiting [walk last_covers $ways {}]
  set in_raw {cover_last_credit_return_in_raw_mode$}
  walk_covers last_covers [lsearch -all -inline -not -regexp $led $in_raw] \
    $waiting
  walk_covers last_covers [lsearch -all -inline -regexp $led $in_raw] \
    [walk last_covers \
      {s_closed {u_fv.u_last.waits && u_fv.u_last.closed}} $waiting]
  task -set <embedded>
}
