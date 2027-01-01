// The remote requests an exit and gets our answer, but its PHY neither stalls
// nor leaves Active. The Adapter waits for the last words of the remote, and
// its own timeout has to end that wait
class adapter_silent_exit_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 3;

  // Time for which the remote's side stays up, in percent of the timeout
  localparam int unsigned STAY_PERCENT = 250;

  `uvm_object_utils(adapter_silent_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("exit_wait_ran_out");
    repeat (ROUNDS) begin
      settle();
      ask_and_stay();
    end
    settle();
  endtask

  local task ask_and_stay();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    sideband_msg_e request = pick_exit();
    bit was_stalled;
    listen_anew();
    p_sequencer.partner.exit_hold_clocks = share(STAY_PERCENT);
    ask_remote(request, 0);
    wait_for_message(SidebandDirectionToRemote, request == SidebandMsgLinkMgmtAdapter0ReqDisable
                                    ? SidebandMsgLinkMgmtAdapter0RspDisable
                                    : SidebandMsgLinkMgmtAdapter0RspLinkReset);
    while (is_up(fdi.status)) begin
      wait_clocks(1);
      was_stalled |= rdi.asks_for_stall || !is_up(rdi.status);
    end
    if (!was_stalled) situation_log::note("exit_wait_ran_out");
    p_sequencer.partner.exit_hold_clocks = 0;
    wait (is_link_down(rdi.status));
  endtask
endclass
