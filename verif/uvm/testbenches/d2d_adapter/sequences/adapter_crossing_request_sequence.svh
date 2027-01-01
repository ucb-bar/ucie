// Request of the remote crosses the end or the start of the link, or the
// Adapter's answer to a request for Disabled. FDI may have requested the same
// state
class adapter_crossing_request_sequence extends adapter_waiting_answer_sequence;
  localparam int unsigned CROSSING_ROUNDS = 60;

  // Clocks from which the answers of the remote count as slow. With such a
  // remote all rounds would reach the time limit of the run
  localparam int unsigned SLOW_ANSWER = 20000;
  localparam int unsigned SLOW_ROUNDS = 15;

  // Messages that fit between the acknowledged stall of RDI and its state
  // change, so that a request still arrives
  localparam int unsigned TRANSITION_MOST = 3;

  // Clocks beyond the request for Disabled and its answer in which the Adapter
  // answers and enters Disabled
  localparam int unsigned ANSWER_TIME_MOST = 20;

  // Clocks from the end of the training. RDI takes a few clocks more to enter
  // Active
  localparam int unsigned ENTRY_TIME_MOST = 3;

  localparam string EARLY_REQUEST = "request_before_rdi_active";

  `uvm_object_utils(adapter_crossing_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    p_sequencer.rdi_sequencer.cfg.gap_delay.set_range(0, 0);
    p_sequencer.rdi_sequencer.cfg.transition_delay.set_range(
        message_clocks(), TRANSITION_MOST * message_clocks());
    p_sequencer.fdi_sequencer.cfg.request_delay.set_range(0, 0);
    situation_log::expect_one(EARLY_REQUEST);
    settle();
    repeat (choose_rounds()) play_round("");
    finish_scene(EARLY_REQUEST);
    settle();
  endtask

  local function int unsigned choose_rounds();
    random_delay answer = p_sequencer.remote_sequencer.cfg.response_delay;
    return answer.maximum > SLOW_ANSWER ? SLOW_ROUNDS : CROSSING_ROUNDS;
  endfunction

  protected virtual task play_round(string scene);
    if (scene == EARLY_REQUEST) cross_link_start();
    else
      randcase
        1: cross_link_end();
        1: cross_link_start();
        1: cross_answer();
        1: cross_own_request();
      endcase
    bring_up();
    wait fork;
  endtask

  local task cross_link_end();
    fork
      command_phy(StatusLinkReset);
    join_none
    ask_as_link_ends(SidebandMsgLinkMgmtAdapter0ReqLinkReset);
  endtask

  // The two dies don't enter Active in the same clock. The remote may enter it
  // first and send a request at once, while our RDI still shows Reset
  local task cross_link_start();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    command_phy(StatusLinkReset);
    fork
      begin
        wait (!rdi.is_present);
        wait (rdi.is_present);
        wait_clocks($urandom_range(ENTRY_TIME_MOST));
        if (rdi.status == StatusReset) situation_log::note(EARLY_REQUEST);
        ask_remote($urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqLinkReset
                                     : SidebandMsgLinkMgmtAdapter0ReqDisable,
                   0);
      end
    join_none
  endtask

  // The remote requests the parity feature only in Retrain. Once it has the
  // answer to its other request it is in Disabled and sends no more requests
  local task cross_answer();
    command_phy(StatusRetrain);
    wait_for_retrain(p_sequencer.fdi_sequencer.link);
    if (p_sequencer.fdi_sequencer.link.status != StatusRetrain) return;
    ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
    wait_clocks($urandom_range(ANSWER_TIME_MOST + 2 * message_clocks()));
    if (p_sequencer.remote_sequencer.has_open_link_request(
            SidebandMsgLinkMgmtAdapter0ReqDisable))
      ask_remote(SidebandMsgParityFeatureReq, 0);
  endtask

  // Both sides request Disabled, and FDI requests Active again as soon as it
  // has entered Disabled. That may be before the answer of the Adapter has left
  local task cross_own_request();
    state_status_e reached;
    fork
      ask_as_link_ends(SidebandMsgLinkMgmtAdapter0ReqDisable);
    join_none
    request_state(RequestDisabled, reached);
  endtask

  local task ask_as_link_ends(sideband_msg_e message);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    repeat (STALL_MOST) begin
      if (rdi.is_leaving) break;
      wait_clocks(1);
    end
    if (!rdi.is_leaving) return;
    wait_clocks($urandom_range(TRANSITION_MOST * message_clocks()));
    ask_remote(message, 0);
  endtask

  local task wait_for_retrain(layer_link_status link);
    repeat (STALL_MOST) begin
      if (link.status == StatusRetrain) return;
      wait_clocks(1);
    end
  endtask
endclass
