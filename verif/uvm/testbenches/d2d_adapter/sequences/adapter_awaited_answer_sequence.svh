// The remote requests an exit and keeps the link up until our answer arrives.
// In random traffic the link mostly ends long before the timeout of the remote,
// so a missing answer could go unnoticed there
class adapter_awaited_answer_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 4;

  // "All timeout values specified are minus 0% and plus 50%", so the remote may
  // wait for this percentage of its 8 ms
  localparam int unsigned PATIENCE_PERCENT = 150;

  // 8 ms of the remote, set by the test. Our own timer may have another
  // value
  realtime remote_timeout;

  // Request arrives at the end of a training, before RDI is in Active
  bit asks_before_active;

  `uvm_object_utils(adapter_awaited_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (remote_timeout == 0) `uvm_fatal("stimulus", "no time for the remote")
    repeat (ROUNDS) begin
      settle();
      wait_for_answer(SidebandMsgLinkMgmtAdapter0ReqLinkReset,
                      SidebandMsgLinkMgmtAdapter0RspLinkReset,
                      "link_reset_open_too_long");
      settle();
      wait_for_answer(SidebandMsgLinkMgmtAdapter0ReqDisable,
                      SidebandMsgLinkMgmtAdapter0RspDisable, "disable_open_too_long");
    end
    settle();
  endtask

  local task start_link();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    command_phy(StatusLinkReset);
    ask_above(RequestActive);
    wait (!rdi.is_present);
    wait (rdi.is_present);
  endtask

  // Notes with a clock of its own that no answer arrived in 8 ms. This shows
  // that the case occurred even if a checker misses it
  local task wait_for_answer(sideband_msg_e request,
                             sideband_msg_e response, string too_long);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    realtime asked_at;
    bit is_noted;
    if (asks_before_active) start_link();
    listen_anew();
    ask_remote(request, 0);
    asked_at = $realtime;
    if (asks_before_active) wait (is_up(rdi.status));
    while (is_up(rdi.status) && !was_heard(SidebandDirectionToRemote, response) &&
           $realtime - asked_at < remote_timeout * PATIENCE_PERCENT / 100) begin
      wait_clocks(1);
      if (!is_noted && $realtime - asked_at >= remote_timeout) begin
        is_noted = 1;
        situation_log::note(too_long);
      end
    end

    // Without an answer the remote takes the link to LinkError
    if (is_up(rdi.status) &&
        $realtime - asked_at >= remote_timeout * PATIENCE_PERCENT / 100)
      command_phy(StatusLinkError);
    wait (is_link_down(rdi.status));
  endtask
endclass
