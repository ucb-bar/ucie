// FDI is still in the Disabled or LinkReset of the last link while the next one
// comes up. The remote requests an exit again as the Protocol Layer requests
// Active. FDI may leave before our answer is sent, and after the answer FDI has
// to go down again, like the remote
class adapter_old_exit_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS_EACH = 6;
  localparam int unsigned STEP_MOST = 30;
  localparam int unsigned STAY_CLOCKS = 40;

  // Request takes a few clocks to arrive, and so do the change of the
  // Protocol Layer and the answer
  localparam int unsigned APART_MOST = 24;
  localparam int unsigned REST_CLOCKS = 200;

  `uvm_object_utils(adapter_old_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned percent = phy.early_training_percent;
    int unsigned end_percent = phy.ends_itself_percent;
    state_request_e rows[$];
    repeat (ROUNDS_EACH) begin
      rows.push_back(RequestLinkReset);
      rows.push_back(RequestDisabled);
    end
    rows.shuffle();
    situation_log::expect_one("left_old_link_reset_before_answer");
    situation_log::expect_one("left_old_disabled_before_answer");
    foreach (rows[i]) begin
      phy.early_training_percent = percent;
      phy.ends_itself_percent = end_percent;
      settle();

      // Remote starts the next link, which this side hasn't requested
      phy.early_training_percent = 100;
      phy.ends_itself_percent = 100;
      ask_over_old_exit(rows[i]);
    end
    phy.early_training_percent = percent;
    phy.ends_itself_percent = end_percent;
    settle();
  endtask

  local task ask_over_old_exit(state_request_e goal);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    bit is_disabled = goal == RequestDisabled;
    state_status_e old_exit = is_disabled ? StatusDisabled : StatusLinkReset;
    int unsigned request_wait = $urandom_range(APART_MOST);
    int unsigned active_wait = $urandom_range(APART_MOST);

    // RDI has to stay in the exit state until the next training has begun
    slow_phy(STAY_CLOCKS);
    ask_above(goal);
    fdi.wait_for_status(old_exit);
    wait (is_link_down(rdi.status));
    wait (is_up(rdi.status) || rdi.status == StatusReset);
    hurry_phy();
    wait (is_up(rdi.status) || rdi.status == StatusReset && rdi.is_present);
    wait_clocks($urandom_range(STEP_MOST));
    if (fdi.status != old_exit) return;
    listen_anew();
    fork
      begin
        wait_clocks(request_wait);
        ask_remote(is_disabled ? SidebandMsgLinkMgmtAdapter0ReqDisable
                               : SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
      end
      begin
        wait_clocks(active_wait);
        ask_above(RequestActive);
      end
      watch_answer(old_exit);
    join
  endtask

  local task watch_answer(state_status_e old_exit);
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    bit is_disabled = old_exit == StatusDisabled;
    sideband_msg_e request = is_disabled ? SidebandMsgLinkMgmtAdapter0ReqDisable
                                             : SidebandMsgLinkMgmtAdapter0ReqLinkReset;
    sideband_msg_e answer = is_disabled ? SidebandMsgLinkMgmtAdapter0RspDisable
                                            : SidebandMsgLinkMgmtAdapter0RspLinkReset;
    bit was_asked_there;
    repeat (REST_CLOCKS) begin
      sideband_packet packet;
      wait_clocks(1);
      while (take_heard(packet)) begin
        if (packet.direction == SidebandDirectionFromRemote && packet.message == request)
          was_asked_there = fdi.status == old_exit;
        if (packet.direction == SidebandDirectionToRemote && packet.message == answer) begin
          if (was_asked_there && fdi.status != old_exit)
            situation_log::note(is_disabled
                                    ? "left_old_disabled_before_answer"
                                    : "left_old_link_reset_before_answer");
          return;
        end
      end
    end
  endtask
endclass
