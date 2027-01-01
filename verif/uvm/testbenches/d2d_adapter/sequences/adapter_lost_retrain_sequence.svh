// Link is lost in a Retrain, and RDI still shows Retrain. A message that
// the remote had queued arrives then, either the answer to our open request for
// Active or an exit request. In other rounds it is dropped. FDI must not enter
// Active for that answer
class adapter_lost_retrain_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 16;

  // RDI stays in Retrain for long enough to receive the message
  localparam int unsigned RETRAIN_MOST = 80;
  localparam int unsigned MESSAGE_DELAY_MOST = 30;

  // Retrain only begins once our request has timed out, or shortly before
  // that
  bit waits_for_timeout;

  `uvm_object_utils(adapter_lost_retrain_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("answer_in_lost_retrain");
    situation_log::expect_one("exit_request_in_lost_retrain");
    repeat (ROUNDS) begin
      settle();
      lose_retrain();
    end
    settle();
  endtask

  // Remote has one request open at a time, and our side may not have
  // answered its request for Active yet
  local function sideband_msg_e pick_message();
    if (p_sequencer.remote_sequencer.has_open_link_request(SidebandMsgLinkMgmtAdapter0ReqActive)
        || $urandom_range(1)) return SidebandMsgLinkMgmtAdapter0RspActive;
    return pick_exit();
  endfunction

  local task lose_retrain();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    int unsigned usual_retrain = phy.lost_retrain_most;
    int unsigned usual_loss = phy.presence_lost_in_retrain_percent;
    int unsigned session;
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    begin_entry();
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
    session = p_sequencer.remote_sequencer.link_session;
    if (waits_for_timeout)
      wait_clocks($urandom_range(2 * timeout_cycles, timeout_cycles));
    if (is_ended(session)) return;
    phy.lost_retrain_most = RETRAIN_MOST;
    phy.presence_lost_in_retrain_percent = 100;
    command_phy(StatusRetrain);
    wait (!rdi.is_present && !rdi.is_training);
    wait_clocks($urandom_range(MESSAGE_DELAY_MOST));

    // PHY may have kept the command for the next link
    if (!is_ended(session)) begin
      `uvm_info("lost_retrain", "message in the lost Retrain", UVM_LOW)
      hand_over(pick_message());
      wait (is_link_down(rdi.status));
    end
    phy.lost_retrain_most = usual_retrain;
    phy.presence_lost_in_retrain_percent = usual_loss;
    p_sequencer.partner.withholds.delete();
  endtask

  // Timeout ends the link, and the next one may be up by now. Our request
  // ended with the old link, so an answer would match no request. The next
  // round tries again
  local function bit is_ended(int unsigned session);
    if (!waits_for_timeout) return 0;
    if (!is_link_down(p_sequencer.rdi_sequencer.link.status) &&
        p_sequencer.remote_sequencer.link_session == session) return 0;
    `uvm_info("lost_retrain", "the timeout ended the link first", UVM_LOW)
    p_sequencer.partner.withholds.delete();
    return 1;
  endfunction
endclass
