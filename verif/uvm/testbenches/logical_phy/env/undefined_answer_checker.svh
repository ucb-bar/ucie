// Design requested another state of RDI from the remote. A response with
// undefined MsgInfo isn't valid, so RDI may enter the state only after a valid
// response
class undefined_answer_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_event #(layer_event, undefined_answer_checker) event_imp;

  int unsigned undefined_answers;
  int unsigned changes_judged;

  // Each response of the design requires a request. Used only by tests that
  // send one request at a time
  bit judges_local_answers;
  local bit owes_answer[sideband_msg_e];

  // Status of the request for each state
  typedef struct packed {
    bit is_requested_now;
    bit is_answered;
    bit had_undefined;
    bit is_requested_by_remote;
  } exit_s;
  local exit_s exits[state_status_e];

  `uvm_component_utils(undefined_answer_checker)

  covergroup answers with function sample(sideband_msg_e message,
                                          bit [15:0] info);
    option.per_instance = 1;
    option.comment = "responses on RDI with an undefined MsgInfo";
    answer: coverpoint message {
      bins answers[] = {SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspRetrain,
                        SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspDisable,
                        SidebandMsgLinkMgmtRdiRspLinkError, SidebandMsgLinkMgmtRdiRspPmnak};
    }
    near: coverpoint $countones(info) {
      bins regular = {1};
      bins stall = {15};
      bins others = {[2:14]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
    answers = new();
  endfunction

  // This checker needs the responses with undefined content, so it subscribes
  // to the monitor
  virtual function void write(sideband_packet t);
    state_status_e state;
    if (t.is_clock_pattern) exits.delete();
    if (t.is_clock_pattern || is_unreadable(t) || route_checker::has_invalid_route(t))
      return;
    if (t.direction == SidebandDirectionFromRemote && is_answer(t.message) &&
        t.has_undefined_info()) begin
      judging_log::note(get_name());
      undefined_answers++;
      answers.sample(t.message, t.message_info);
    end
    if (t.direction == SidebandDirectionToRemote && is_on_rdi(t.message) && !t.is_stall() &&
        t.info_seen() != 0)
      `uvm_error("local_msginfo_defined", $sformatf(
          "expected MsgInfo 0000 or a Stall from the design, actual %s",
          t.convert2string()))
    if (judges_local_answers) judge_local_access_answer(t);
    if (!leads_to(t.message, state)) return;
    if (!exits.exists(state)) exits[state] = '0;
    if (!is_answer(t.message)) begin
      if (t.direction == SidebandDirectionToRemote) exits[state].is_requested_now = 1;
      else exits[state].is_requested_by_remote = 1;
    end else if (t.direction == SidebandDirectionFromRemote && !t.is_stall()) begin
      if (t.has_undefined_info()) exits[state].had_undefined = 1;
      else exits[state].is_answered = 1;
    end
  endfunction

  local function bit is_answer(sideband_msg_e message);
    return sideband_message_table::get().is_link_management_response(message) &&
           message inside {
               SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspRetrain,
               SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspDisable,
               SidebandMsgLinkMgmtRdiRspLinkError, SidebandMsgLinkMgmtRdiRspPmnak};
  endfunction

  local function void judge_local_access_answer(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    sideband_msg_e request = SidebandMsgUndefined;
    if (!is_on_rdi(t.message)) return;
    if (!is_answer(t.message)) begin
      if (t.direction == SidebandDirectionFromRemote) owes_answer[t.message] = 1;
      return;
    end
    if (t.direction != SidebandDirectionToRemote || t.is_stall()) return;
    foreach (owes_answer[open])
      if (messages.answers(t.message, open)) request = open;
    if (request == SidebandMsgUndefined)
      `uvm_error("resp_has_req", $sformatf(
          "expected no response without a request, actual %s",
          t.convert2string()))
    else owes_answer.delete(request);
  endfunction

  local function bit is_on_rdi(sideband_msg_e message);
    return is_answer(message) || message inside {
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqRetrain,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable,
        SidebandMsgLinkMgmtRdiReqLinkError, SidebandMsgLinkMgmtRdiReqL1,
        SidebandMsgLinkMgmtRdiReqL2};
  endfunction

  local function bit leads_to(sideband_msg_e message,
                              output state_status_e state);
    case (message)
      SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiRspRetrain:
        state = StatusRetrain;
      SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiRspLinkReset:
        state = StatusLinkReset;
      SidebandMsgLinkMgmtRdiReqDisable, SidebandMsgLinkMgmtRdiRspDisable:
        state = StatusDisabled;
      default: return 0;
    endcase
    return 1;
  endfunction

  virtual function void write_event(layer_event t);
    state_status_e state = state_status_e'(t.now.pl_state_sts);
    if (t.kind != LayerEventStatusChanged) return;

    // In LinkReset the old link has ended, and the remote may have left when
    // the design continues to Disabled
    if (exits.exists(state) && t.past.pl_state_sts != StatusLinkReset)
      judge(state, exits[state]);
    exits.delete();
  endfunction

  local function void judge(state_status_e state, exit_s way);
    if (!way.is_requested_now || way.is_requested_by_remote) return;
    judging_log::note(get_name());
    changes_judged++;
    if (!way.is_answered)
      `uvm_error("state_needs_valid_resp", $sformatf(
          "expected a regular response before %s, actual %s", state.name(),
          way.had_undefined ? "one with an undefined MsgInfo" : "none"))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("undefined_resps", $sformatf(
        "%0d arrived from the remote, %0d changes of RDI checked",
        undefined_answers, changes_judged), UVM_LOW)
  endfunction
endclass
