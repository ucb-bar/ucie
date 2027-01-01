// After a Retrain the remote answers our request for Active and never sends its
// own. Our Protocol Layer then requests LinkReset or Disabled, and the remote
// grants the exit as the timeout for its own request ends. With this answer
// both dies have agreed, and no timeout may occur after it
class adapter_granted_exit_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 12;

  // Clocks before the end of the timeout at which our request leaves
  localparam int unsigned AHEAD = 60;

  // Answer needs a few clocks on the wires
  localparam int LEAD_LEAST = -4;
  localparam int LEAD_MOST = 10;
  localparam int CLOSE_CLOCKS = 6;

  // Time for which RDI stays up, in percent of the timeout
  localparam int unsigned STAY = 300;

  `uvm_object_utils(adapter_granted_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("granted_as_time_ends");
    repeat (ROUNDS) begin
      settle();
      leave_after_retrain($urandom_range(1));
    end
    settle();
  endtask

  local task leave_after_retrain(bit is_for_disabled);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    sideband_msg_e request = is_for_disabled ?
        SidebandMsgLinkMgmtAdapter0ReqDisable : SidebandMsgLinkMgmtAdapter0ReqLinkReset;
    sideband_msg_e answer =
        sideband_message_table::get().response_to(request);
    realtime ends_at;
    withhold(SidebandMsgLinkMgmtAdapter0ReqActive);
    withhold(answer);
    p_sequencer.partner.new_request_percent = 100;
    listen_anew();
    command_phy(StatusRetrain);
    rdi.wait_for_status(StatusRetrain);
    ask_above(RequestActive);
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
    ends_at = $realtime + timeout_cycles * clock_period;
    slow_phy(share(STAY));
    wait_clocks(timeout_cycles - AHEAD);
    ask_above(is_for_disabled ? RequestDisabled : RequestLinkReset, 1);
    wait_clocks(AHEAD - LEAD_LEAST - $urandom_range(LEAD_MOST - LEAD_LEAST));
    if (was_heard(SidebandDirectionToRemote, request)) begin
      hand_over(answer);
      note_grant(answer, ends_at);
    end
    wait (is_link_down(fdi.status));
    hurry_phy();
    wait (is_link_down(rdi.status));
    p_sequencer.partner.withholds.delete();
    p_sequencer.partner.new_request_percent = 50;
    wait fork;
  endtask

  local task note_grant(sideband_msg_e answer, realtime ends_at);
    realtime distance;
    wait_for_message(SidebandDirectionFromRemote, answer);
    distance = $realtime - ends_at;
    `uvm_info("grant", $sformatf(
        "last bit %0.0f clocks after the end of the time",
        distance / clock_period), UVM_LOW)
    if (distance > -CLOSE_CLOCKS * clock_period &&
        distance < CLOSE_CLOCKS * clock_period)
      situation_log::note("granted_as_time_ends");
  endtask
endclass
