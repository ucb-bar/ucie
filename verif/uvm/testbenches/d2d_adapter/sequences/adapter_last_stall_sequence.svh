// Remote sends a Stall just before the timeout of the Adapter, once for
// every message that has a Stall form. The message itself never arrives, so the
// restarted wait has to end as well
class adapter_last_stall_sequence extends adapter_base_sequence;
  localparam int unsigned TRIES = 3;

  realtime timeout;
  realtime clock_period;

  // Clocks from the Stall to the end of the wait
  int unsigned lead_least = 0;
  int unsigned lead_most = adapter_timeout_sequence::AIM_CLOCKS;

  // Prefix of the scene that each message has to reach, followed by the name of
  // the message
  string scene = "last_stall_";

  local sideband_msg_e stalled[] = '{
      SidebandMsgAdvCapAdapter, SidebandMsgFinCapAdapter, SidebandMsgAdvCapCxl,
      SidebandMsgFinCapCxl,
      SidebandMsgMultiProtAdvCapAdapter, SidebandMsgMultiProtFinCapAdapter,
      SidebandMsgLinkMgmtAdapter0ReqActive, SidebandMsgLinkMgmtAdapter0RspActive,
      SidebandMsgLinkMgmtAdapter0RspLinkReset, SidebandMsgLinkMgmtAdapter0RspDisable};

  `uvm_object_utils(adapter_last_stall_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    foreach (stalled[i])
      situation_log::expect_one({scene, stalled[i].name()});
    settle();
    repeat (TRIES) begin
      stalled.shuffle();
      foreach (stalled[i]) wait_twice(stalled[i]);
    end
  endtask

  local task wait_twice(sideband_msg_e message);
    adapter_timeout_sequence wait_for_it =
        adapter_timeout_sequence::type_id::create("wait_for_it");

    // All capability messages belong to one wait
    bit is_capability = message inside {
        SidebandMsgAdvCapAdapter, SidebandMsgFinCapAdapter, SidebandMsgAdvCapCxl,
        SidebandMsgFinCapCxl,
        SidebandMsgMultiProtAdvCapAdapter, SidebandMsgMultiProtFinCapAdapter};
    wait_for_it.timeout = timeout;
    wait_for_it.clock_period = clock_period;
    wait_for_it.last_stall = message;
    wait_for_it.lead_least = lead_least;
    wait_for_it.lead_most = lead_most;
    if (!wait_for_it.randomize() with {
          stalls == 1;
          missing == (is_capability ? SidebandMsgAdvCapAdapter : message);
        }) `uvm_fatal("randomize", message.name())
    wait_for_it.start(p_sequencer, this);
  endtask
endclass
