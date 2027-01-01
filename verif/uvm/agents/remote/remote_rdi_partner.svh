// RDI state of the remote that its PHY depends on. This is whether data may
// still start, and which transition ended Active
class remote_rdi_partner extends sideband_rdi_partner;
  // Shared with the messages of the training
  message_spoiler spoiler;
  remote_link_status status;

  // Minimum residency of the design in a state before its timeout
  realtime residency_limit;

  // Request to leave Active is pending, and data in transmission completes
  bit is_leaving;

  // Response that ended the last Active
  sideband_msg_e exit_message;

  // State that the remote's Adapter requests in place of Active after the next
  // training, once
  sideband_msg_e wanted_after_training = SidebandMsgUndefined;
  local bit is_leaving_retrain;

  // Remote ended the link on its own and doesn't respond any more
  local bit is_message_corrupted_now;

  // Number of responses with undefined MsgInfo that precede each response, and
  // the delay after each of them. The valid response may be omitted
  int unsigned undefined_answers;
  realtime undefined_answer_gap;
  bit suppresses_true_answer;
  int unsigned undefined_answers_sent;
  local int unsigned undefined_planned[sideband_msg_e];

  // Remaining copies of a message that is sent twice
  local int unsigned copies_left[sideband_msg_e];

  // Withholds the response to a LinkReset or Disabled request of the design
  bit holds_exit_answer;

  // Withholds the response to a request for a power state or for Active too
  bit holds_answers;

  // The same for the remote's own request for Active
  bit holds_active_request;

  // Withholds the response to a Retrain request, and the remote stays in Active
  bit holds_retrain_answer;

  // Requests of the remote carry values in MsgInfo, which is reserved there
  bit fills_reserved_info;

  localparam int unsigned NEAR_VALUES_PERCENT = 40;

  `uvm_object_utils(remote_rdi_partner)

  function new(string name = "");
    super.new(name);
  endfunction

  function void start_bring_up();
    is_leaving = 0;
    is_message_corrupted_now = 0;
    exit_message = SidebandMsgUndefined;
    is_leaving_retrain = wanted_after_training != SidebandMsgUndefined;
    if (is_leaving_retrain) plan(wanted_after_training);
    else link_trained();
    wanted_after_training = SidebandMsgUndefined;
  endfunction

  // Returns once both Adapters are in Active, or once the design accepted the
  // other requested state
  task wait_for_link(output bit is_up);
    if (is_leaving_retrain) wait (exit_message != SidebandMsgUndefined);
    else wait_for_active();
    is_up = !is_leaving_retrain;
    is_leaving_retrain = 0;
  endtask

  // Remote's data source stops first, so that no data remains
  function void stop_data();
    is_leaving = 1;
  endfunction

  function void break_link();
    stop_data();
    is_message_corrupted_now = 1;
  endfunction

  function void request_retrain();
    plan(SidebandMsgLinkMgmtRdiReqRetrain);
  endfunction

  // For any other state that the remote's Adapter requests
  function void request_state(sideband_msg_e message);
    plan(message);
  endfunction

  // Handshake that ends LINKINIT is part of the training
  protected virtual function void plan(sideband_msg_e message,
                                       bit [15:0] message_info = 0,
                                       bit [63:0] data = 0);
    if (is_answer(message) && undefined_answers > 0 && message_info == 0) begin
      plan_undefined(message);
      return;
    end
    if (message inside {SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspDisable} &&
        holds_exit_answer ||
        message inside {SidebandMsgLinkMgmtRdiRspPmnak, SidebandMsgLinkMgmtRdiRspActive} &&
        holds_answers ||
        message == SidebandMsgLinkMgmtRdiReqActive && holds_active_request ||
        message == SidebandMsgLinkMgmtRdiRspRetrain && holds_retrain_answer) begin
      plan_when_released(message);
      return;
    end
    if (fills_reserved_info && !is_answer(message))
      message_info = draw_undefined_info();
    if (message inside {SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiRspActive} &&
        spoiler.strikes(message)) begin
      spoiler.note_undefined_message();
      if (spoiler.withholds_credits_from_remote()) return;
      if (spoiler.fault == MessageFaultDelayed) begin
        plan_late(message, message_info, data);
        return;
      end
      copies_left[message] = 2;
      super.plan(message, message_info, data);
    end
    super.plan(message, message_info, data);
  endfunction

  local static function bit is_answer(sideband_msg_e message);
    return message inside {
        SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspRetrain,
        SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspDisable,
        SidebandMsgLinkMgmtRdiRspLinkError, SidebandMsgLinkMgmtRdiRspPmnak};
  endfunction

  // Neither the regular answer nor a Stall, and often only one bit from either
  local static function bit [15:0] draw_undefined_info();
    bit [15:0] info = 16'(1) << $urandom_range(15);
    if (happens(NEAR_VALUES_PERCENT)) return $urandom_range(1) ? info : ~info;
    return 16'($urandom_range(32'hFFFE, 1));
  endfunction

  local function void plan_undefined(sideband_msg_e message);
    int unsigned planned_in = generation;
    fork
      begin
        repeat (undefined_answers) begin
          if (generation != planned_in) break;
          undefined_planned[message]++;
          undefined_answers_sent++;
          spoiler.note_undefined_message();
          super.plan(message, draw_undefined_info());
          #(undefined_answer_gap);
        end
        undefined_planned.delete(message);
        if (generation == planned_in && !suppresses_true_answer)
          super.plan(message);
      end
    join_none
  endfunction

  // Response with undefined MsgInfo isn't recorded as a message of the remote
  virtual function void note_departure(sideband_msg_e message);
    if (undefined_planned.exists(message) && undefined_planned[message] > 0)
      undefined_planned[message]--;
    else super.note_departure(message);
  endfunction

  // Response to a link that has ended in the meantime isn't sent
  local function void plan_when_released(sideband_msg_e message);
    int unsigned planned_in = generation;
    fork
      begin
        wait (!holds_exit_answer && !holds_answers && !holds_retrain_answer &&
              !holds_active_request);
        if (generation == planned_in) super.plan(message);
      end
    join_none
  endfunction

  local function void plan_late(sideband_msg_e message,
                                bit [15:0] message_info, bit [63:0] data);
    fork
      begin
        spoiler.hold_back(residency_limit);
        super.plan(message, message_info, data);
      end
    join_none
  endfunction

  // Once the remote has followed the design into a state, its own request for a
  // state is stale. LinkError can still occur in each of these states
  virtual function bit is_stale(planned_message_s message);
    if (is_message_corrupted_now && message.message inside {SidebandMsgLinkMgmtRdiRspRetrain,
                                             SidebandMsgLinkMgmtRdiRspLinkReset,
                                             SidebandMsgLinkMgmtRdiRspDisable})
      return 1;
    if (message.message inside {SidebandMsgLinkMgmtRdiReqLinkReset,
                                SidebandMsgLinkMgmtRdiReqDisable,
                                SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2} &&
        message.generation != generation) return 1;
    note_copy(message.message);
    return super.is_stale(message);
  endfunction

  // Called directly before a message is sent. The remote may have entered
  // ACTIVE since the first of two copies, and the second one is then equally
  // unexpected
  local function void note_copy(sideband_msg_e message);
    if (!copies_left.exists(message)) return;
    copies_left[message]--;
    if (copies_left[message] > 0) return;
    spoiler.note_undefined_message(message);
    copies_left.delete(message);
  endfunction

  // Die whose sideband isn't active yet receives nothing
  virtual function void observe(sideband_packet packet);
    if (packet.direction == SidebandDirectionFromRemote && is_answer(packet.message) &&
        packet.has_undefined_info()) return;
    if (status.state inside {StateReset, StateSbInit}) begin
      is_message_corrupted_now = 0;
      return;
    end
    if (packet.message inside {SidebandMsgLinkMgmtRdiReqRetrain,
                               SidebandMsgLinkMgmtRdiReqLinkReset,
                               SidebandMsgLinkMgmtRdiReqDisable,
                               SidebandMsgLinkMgmtRdiReqLinkError}) is_leaving = 1;
    if (packet.message inside {SidebandMsgLinkMgmtRdiRspRetrain,
                               SidebandMsgLinkMgmtRdiRspLinkReset,
                               SidebandMsgLinkMgmtRdiRspDisable,
                               SidebandMsgLinkMgmtRdiRspLinkError} &&
        (is_in_active() || is_leaving_retrain)) exit_message = packet.message;

    // Refused power state leaves the link unchanged
    if (packet.direction == SidebandDirectionToRemote &&
        packet.message == SidebandMsgLinkMgmtRdiRspPmnak) is_leaving = 0;
    super.observe(packet);
  endfunction
endclass
