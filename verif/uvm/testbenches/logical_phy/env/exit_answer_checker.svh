// LinkReset, Disabled or Retrain request of the design that the remote never
// answers. RDI enters LinkError once the time limit has expired, and not
// before. The time starts at the last bit of the request.
//
// Active request that a LinkReset or Disabled of the remote overtakes no
// longer requires a response. RDI enters the requested state. It may pass
// through Active, but only once each side has responded to the other's request
// for Active. From there it may continue to Retrain if an Adapter requests that
// or if the link trains again, but not return to Active. Retrain can't be
// entered from Reset. The state is left for Reset, or from LinkReset for
// Disabled, and not for LinkError.
//
// Two points are interpretations. The spec assigns the time limit to each
// request and doesn't mention a request that is overtaken. The spec also gives
// no time limit for RDI to enter the state, so the 8 ms for which the remote
// waits for the response are used
class exit_answer_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_event #(layer_event, exit_answer_checker) event_imp;

  realtime handshake_limit;
  software_status_checker software_status;

  // Design's timers may run for up to 1.5 times the limit
  localparam real LATEST_SHARE = 1.5;

  localparam bit [15:0] STALL_INFO = 16'hFFFF;
  localparam logic [3:0] PHYRETRAIN_CODE = 6;

  virtual control_if control_vif;

  // Request on the wire, and the message that counts as its response
  local sideband_msg_e awaited;
  local realtime request_time;
  local int unsigned waits;

  // LinkError may have another reason, and the time limit then doesn't apply
  local bit has_other_reason;

  // Design's Active request since the last change of RDI, and whether the
  // remote has requested LinkReset or Disabled since then
  local bit is_active_open;
  local bit is_active_overtaken;

  // States that the remote has requested since then, and whether RDI has
  // entered them
  local state_status_e requested_rates[$];
  local bit is_followed;

  // Responses of the remote and of the design, and the step that both of
  // them permit
  local bit is_answered;
  local bit has_answered;
  local bit went_active;

  // Step from there to Retrain, and whether the remote requests it
  local bit went_retrain;
  local bit is_retrain_requested;
  local int unsigned overtakes;
  int unsigned overtaken_answered;
  int unsigned overtaken_by_active;
  int unsigned overtaken_by_retrain;
  int unsigned overtaken_judged;

  // Cases without a check, as LinkError had another reason
  int unsigned overtaken_set_apart;

  int unsigned timeouts_judged;
  int unsigned answers_seen;

  `uvm_component_utils(exit_answer_checker)

  covergroup timeouts with function sample(sideband_msg_e request);
    option.per_instance = 1;
    option.comment = "exits that the remote never responds to";
    asked: coverpoint request {
      bins linkreset = {SidebandMsgLinkMgmtRdiReqLinkReset};
      bins disabled = {SidebandMsgLinkMgmtRdiReqDisable};
      bins retrain = {SidebandMsgLinkMgmtRdiReqRetrain};
    }
  endgroup

  // Current design never passes through Active in this case. A hit means a
  // change of the design, or a request that arrives after both responses
  covergroup ways_down with function sample(bit is_answered, bit has_answered,
                                            bit went_active, bit went_retrain);
    option.per_instance = 1;
    option.comment = "An Active request that is overtaken, as RDI follows";
    answers: coverpoint {is_answered, has_answered} {
      bins none_or_local = {2'b00, 2'b01};
      bins the_remotes = {2'b10};
      bins both = {2'b11};
    }
    through_active: coverpoint went_active;
    through_retrain: coverpoint went_retrain;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
    awaited = SidebandMsgUndefined;
    timeouts = new();
    ways_down = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) return;
    follow_active(t);
    if (t.direction == SidebandDirectionToRemote) begin
      if (t.message == SidebandMsgTrainErrorEntryReq) has_other_reason = 1;
      if (t.message inside {SidebandMsgLinkMgmtRdiReqLinkReset,
                            SidebandMsgLinkMgmtRdiReqDisable,
                            SidebandMsgLinkMgmtRdiReqRetrain}) start_wait(t.message);
      return;
    end
    if (t.message inside {SidebandMsgLinkMgmtRdiReqLinkError, SidebandMsgTrainErrorEntryReq})
      has_other_reason = 1;
    if (awaited == SidebandMsgUndefined) return;
    if (t.message == answer_to(awaited) && t.message_info == 0 ||
        t.message inside {SidebandMsgLinkMgmtRdiReqLinkReset,
                          SidebandMsgLinkMgmtRdiReqDisable}) begin
      judging_log::note(get_name());
      answers_seen++;
      stop_wait();
    end else if (t.message == answer_to(awaited) &&
                 t.message_info == STALL_INFO) start_wait(awaited);
  endfunction

  // LinkError is correct when an Adapter requests it. RDI goes down with the
  // remote's request, so no other end of the link can occur in between. A Stall
  // leaves the request pending
  local function void follow_active(sideband_packet t);
    bit is_ours = t.direction == SidebandDirectionToRemote;
    if (is_ours && t.message == SidebandMsgLinkMgmtRdiReqActive) is_active_open = 1;
    if (!is_ours && t.message == SidebandMsgLinkMgmtRdiReqLinkError) set_apart();
    if (!is_ours && t.message == SidebandMsgLinkMgmtRdiReqRetrain) is_retrain_requested = 1;
    if (t.message == SidebandMsgLinkMgmtRdiRspActive && t.message_info == 0) begin
      if (is_ours) has_answered = 1;
      else is_answered = is_active_open;
    end
    if (!is_ours && is_active_open &&
        t.message inside {SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable})
    begin
      if (!is_active_overtaken) begin
        overtaken_answered += 32'(is_answered);
        fork
          judge_open_end(++overtakes);
        join_none
      end
      is_active_overtaken = 1;
      requested_rates.push_back(t.message == SidebandMsgLinkMgmtRdiReqDisable ?
                          StatusDisabled : StatusLinkReset);
    end
  endfunction

  local function void set_apart();
    if (is_active_overtaken) overtaken_set_apart++;
    forget_active();
  endfunction

  local function void forget_active();
    is_active_open = 0;
    is_active_overtaken = 0;
    requested_rates.delete();
    is_followed = 0;
    is_answered = 0;
    went_active = 0;
    went_retrain = 0;
    is_retrain_requested = 0;
    overtakes++;
  endfunction

  // Remote times out after that time
  local task judge_open_end(int unsigned number);
    #(handshake_limit);
    if (overtakes != number || is_followed) return;
    `uvm_error("active_req_superseded", $sformatf(
        "expected %s within %0t of the remote's request, actual none%s",
        requested_rates[$].name(), handshake_limit,
        went_active ? " after Active" : ""))
    forget_active();
  endtask

  // Allowed once, and only on the transition to the requested state
  local function bit is_way_through(layer_event t);
    return t.now.pl_state_sts == StatusActive && !is_followed &&
           !went_active && is_answered && has_answered;
  endfunction

  // After that step Retrain is correct under the same conditions as in any
  // Active state
  local function bit is_retrain_right(layer_event t);
    return t.now.pl_state_sts == StatusRetrain &&
           t.past.pl_state_sts == StatusActive &&
           went_active && !went_retrain && !is_followed &&
           (is_retrain_requested || t.past.lp_state_req == RequestRetrain ||
            control_vif.link_state === PHYRETRAIN_CODE);
  endfunction

  local function void judge_overtaken(layer_event t);
    state_status_e from = state_status_e'(t.past.pl_state_sts);
    state_status_e next = state_status_e'(t.now.pl_state_sts);
    if (is_active_overtaken && is_way_through(t)) begin
      went_active = 1;
      overtaken_by_active++;
    end else if (is_active_overtaken && is_retrain_right(t)) begin
      went_retrain = 1;
      overtaken_by_retrain++;
    end else if (is_active_overtaken) begin
      if (t.now.pl_state_sts == StatusLinkError)
        `uvm_error("active_req_superseded",
                   {"expected LinkReset or Disabled as the remote requested while ",
                    "the design's Active request was open, actual LinkError"})
      else if (!is_right_step(t))
        `uvm_error("active_req_superseded", $sformatf(
            {"expected %s after %s, as the remote requested %s while the design's ",
             "Active request was open, actual %s"},
            is_followed ? "Reset" : requested_rates[$].name(),
            from.name(), requested_rates[$].name(), next.name()))
      if (!is_followed)
        ways_down.sample(is_answered, has_answered || went_active, went_active,
                         went_retrain);
      is_followed = 1;
      if (!(t.now.pl_state_sts inside {StatusLinkReset, StatusDisabled}))
        count_overtaken();
    end else forget_active();
  endfunction

  // Local Adapter may request one of the two states as well
  local function bit is_right_step(layer_event t);
    logic [3:0] next = t.now.pl_state_sts;
    if (t.past.pl_state_sts == StatusLinkReset && next == StatusDisabled ||
        is_followed && next == StatusReset) return 1;
    return !is_followed &&
           (next inside {requested_rates} ||
            next == StatusLinkReset &&
                t.past.lp_state_req == RequestLinkReset ||
            next == StatusDisabled &&
                t.past.lp_state_req == RequestDisabled);
  endfunction

  local function void count_overtaken();
    judging_log::note(get_name());
    overtaken_judged++;
    forget_active();
  endfunction

  local static function sideband_msg_e answer_to(sideband_msg_e t);
    case (t)
      SidebandMsgLinkMgmtRdiReqDisable: return SidebandMsgLinkMgmtRdiRspDisable;
      SidebandMsgLinkMgmtRdiReqRetrain: return SidebandMsgLinkMgmtRdiRspRetrain;
      default:                          return SidebandMsgLinkMgmtRdiRspLinkReset;
    endcase
  endfunction

  virtual function void write_event(layer_event t);
    if (t.now.lp_linkerror === 1) has_other_reason = 1;
    if (t.now.lp_linkerror === 1) set_apart();
    if (t.kind == LayerEventResetStarted) begin
      forget_active();
      has_answered = 0;
      stop_wait();
    end
    if (t.kind != LayerEventStatusChanged) return;
    judge_overtaken(t);
    has_answered = 0;
    if (t.now.pl_state_sts == StatusLinkError) judge_early();
    if (is_link_down(t.now.pl_state_sts)) stop_wait();
    if (is_active(t.now.pl_state_sts)) has_other_reason = 0;
  endfunction

  local function void start_wait(sideband_msg_e request);
    awaited = request;
    request_time = $realtime;
    waits++;
    fork
      judge_late(waits);
    join_none
  endfunction

  local function void stop_wait();
    awaited = SidebandMsgUndefined;
    waits++;
  endfunction

  local function void judge_early();
    realtime waited = $realtime - request_time;
    if (awaited == SidebandMsgUndefined || has_other_reason) return;
    judging_log::note(get_name());
    timeouts_judged++;
    timeouts.sample(awaited);
    software_status.expect_timeout();
    if (waited < handshake_limit)
      `uvm_error("exit_timeout", $sformatf(
          "expected LinkError %0t after %s, actual after %0t", handshake_limit,
          awaited.name(), waited))
  endfunction

  local task judge_late(int unsigned wait_number);
    #(handshake_limit * LATEST_SHARE);
    if (waits != wait_number || has_other_reason) return;
    judging_log::note(get_name());
    timeouts_judged++;
    `uvm_error("exit_timeout", $sformatf(
        "expected LinkError %0t after %s, actual none after %0t",
        handshake_limit, awaited.name(), $realtime - request_time))
    stop_wait();
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("exit_resps", $sformatf(
        {"%0d responses, %0d Active requests overtaken by LinkReset or ",
         "Disabled, %0d of them not checked, %0d with a response regardless, %0d ",
         "on the way through Active, %0d of them through Retrain, %0d without ",
         "a checked response"},
        answers_seen,
        overtaken_judged + overtaken_set_apart, overtaken_set_apart,
        overtaken_answered, overtaken_by_active, overtaken_by_retrain,
        timeouts_judged), UVM_LOW)
  endfunction
endclass
