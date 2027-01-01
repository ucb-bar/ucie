# Flow holds rst low after the start, but a reset during operation also
# needs checking. So rst is free after one cycle, which clears the resettable
# flops.
reset -none
assume -bound 1 -name assume_sideband_channel_starts_in_reset {rst}

# Target with a parts.txt runs its asserts and its covers in two parallel
# sessions, as no cover needs a proof. Other targets do both in one.
set session all
if {[info exists env(VERIF_PART)]} { set session $env(VERIF_PART) }

source $verif_root/formal/sideband/logphy_sideband_channel/helpers.tcl
proc in_task {task p} { return [regsub {^[^:]*::} $p ${task}::] }
# Whether a check is proven, in the task that contains it if there is one
proc is_proven {p} {
  global result_task
  if {[info exists result_task($p)]} { set p [in_task $result_task($p) $p] }
  return [expr {[get_status $p] eq "proven"}]
}

set left {}
set covers {}
if {$session ne "covers"} {
  source $verif_root/formal/sideband/logphy_sideband_channel/rules.tcl
}
if {$session ne "asserts"} {
  source $verif_root/formal/sideband/logphy_sideband_channel/covers.tcl
}

# Covers that no lead or walk has reached continue with the rest
set rest {}
foreach p $covers {
  if {[info exists result_task($p)] &&
      [get_status [in_task $result_task($p) $p]] ne "covered"} {
    puts "COVERS $result_task($p) didn't reach $p"
    unset result_task($p)
  }
  if {![info exists result_task($p)]} { lappend rest $p }
}
if {$session ne "covers"} {
  foreach p $asserts {
    if {![info exists result_task($p)] && $p ni $left} { lappend rest $p }
  }
}
foreach p $asserts { catch { assert -clear_helper $p } }
prove -property $rest -with_proven -time_limit 30m

# Remaining covers mostly need pl_traffic_bounded, where no packet arrives
# before RAW mode has lasted long enough. So the search continues from where the
# first Link is up. The inputs that never change are fixed to values that keep
# the search short, and the others until then, or permanently where these covers
# don't need them.
set deep {}
foreach p $rest {
  if {$p in $covers && [get_status $p] ni {covered unreachable}} {
    lappend deep $p
  }
}
puts "COVERS deep [llength $deep] to go"
if {[llength $deep]} {
  task -create deep -source_task <embedded> -copy_assumes -copy_stopats \
    -copy $deep
  task -set deep
  assume -name assume_deep_reset {@(posedge clk) ##1 !rst}
  assume -name assume_deep_free {@(posedge clk)
    u_fv.adapter_keeps_credits && u_fv.traffic_pauses_enabled &&
    !u_fv.next_ltsm_message_is_response &&
    !u_fv.request_abandoned && !u_fv.stall_ends_response &&
    !u_fv.remote_exceeds_request_limit}
  assume -name assume_deep {@(posedge clk)
    u_fv.link_traffic_bounded && !linkReset && !layer_in_valid &&
    !u_fv.deserializer_invalid && !u_fv.deserializer_control_parity_error}
  assume -name assume_deep_quiet {@(posedge clk) u_fv.tx_packet_mode_q ||
    !rdi_in_valid && !u_fv.deserializer_valid &&
      !u_fv.u_deserializer_pins.packet_arrives &&
      (link_ctrl_txMode || link_ctrl_freezeAcceptingPackets)}
  # Clocks stop only where a packet waits for them
  assume -name assume_deep_hold {@(posedge clk)
    !rdi_txHold || u_fv.cycles_since_link_arrival < 7'd16}
  set up [walk deep [to_first_link d] {}]
  # Packet takes some 80 cycles on the link. So the search restarts from where
  # one has arrived, which is the remote's request, its message and the answer
  # to ours.
  set points [list $up]
  foreach ways {
    {d_asks u_fv.remote_request_received d_asked u_fv.pl_request_first_phase
     d_answers u_fv.remote_response_waiting}
    {d_tells u_fv.received_adapter_message}
    {d_ours {u_fv.local_request_accepted && !u_fv.local_request_is_loopback}
     d_away {u_fv.local_request_state == u_fv.RESPONSE_AWAITED &&
       link_ctrl_rxMode}
     d_answered u_fv.local_response_queued}
  } {
    set last $up
    foreach {way point} $ways {
      set last [walk deep [list $way $point] $last]
      lappend points $last
    }
  }
  foreach point $points {
    if {[get_status $point] ne "covered"} continue
    array unset dealt
    set turn 0
    foreach p $deep {
      if {[get_status [in_task deep $p]] eq "covered"} continue
      lappend dealt([expr {[incr turn] % $threads}]) [in_task deep $p]
    }
    foreach {thread there} [array get dealt] {
      prove_back 1 -property $there -from $point -time_limit 4m \
        -engine_mode {Ht}
    }
    wait_back
  }
  foreach p $deep {
    if {[get_status [in_task deep $p]] eq "covered"} { set result_task($p) deep }
  }
  task -set <embedded>
}
if {$session ne "covers"} {
  if {[llength $left]} {
    prove -property $left -with_proven -time_limit 30m
  }
  show_facts $rules
  set open {}
  foreach p $asserts { if {![is_proven $p]} { lappend open $p } }
  puts "LEANS [llength $open] of [llength $asserts] asserts open $open"
}
