// Remote's TX adjust requests. "The UCIe Module Partner responds with a
// {RECAL.track tx adjust resp} sideband message after receiving the
// {RECAL.track tx adjust req}", and has "to prevent the 8-ms timeout for this
// handshake", where each Stall restarts the time.
//
// Design may drop a request once its LTSM has left ACTIVE, because "this
// compensation only occurs while the LTSM is in Active state", and the remote
// then "must finish the Runtime Recalibration flow". That a response is
// required only in ACTIVE is an interpretation of this text. A response outside
// of ACTIVE is still allowed.
//
// "Any Tx adjustments must be stopped if the {RECAL.track pattern done req}
// sideband message is received, and no subsequent {RECAL.track tx adjust resp}
// sideband message is sent." A response that was queued at that time may still
// be sent, and the remote ignores it. Such a response has to precede the
// {pattern done resp} of the design, with the sideband busy from the request
// until then.
//
// TX adjust request outside of a recalibration is out of order. The spec
// requires a response to each such request, so one response is allowed. It has
// to report that the drift isn't compensated, because compensation requires a
// recalibration in ACTIVE.
//
// Remote's request for the end of the pattern gets a response in each
// state. "Upon receiving the {RECAL.track pattern done req}" the design "stops
// sending the pattern and sends the {RECAL.track pattern done resp}". That the
// request for the pattern gets a response outside of ACTIVE as well is an
// interpretation
class adjustment_answer_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_message #(sideband_packet, adjustment_answer_checker)
      unexpected_message_imp;

  realtime handshake_limit;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] TRAINERROR_CODE = 7;
  local virtual control_if control_vif;

  local bit is_open;
  local realtime pending_since;

  // Requests for the pattern and for its end without a response
  local realtime request_time[sideband_msg_e];
  int unsigned requests_judged;

  int unsigned answers_judged;
  local realtime longest_answer;

  // Number of requests received while the design was outside of ACTIVE, or that
  // left ACTIVE before the response, and how many of the former got a response
  int unsigned came_late;
  int unsigned answered_late;
  int unsigned left_open;
  local bit is_late;

  // Requests that may still get their final response
  local int unsigned repair_requests_pending;

  // Arrival times of the out-of-order requests that may still get their one
  // response, up to the time limit of a handshake. After the design changed its
  // state only a response that had started before the change counts
  local realtime unexpected_message_pending[$];
  local realtime unexpected_message_remaining[$];
  local realtime unexpected_message_end_time;
  int unsigned unexpected_messages_seen;
  int unsigned unexpected_messages_answered;

  // Design has responded to the end of the flow
  local bit is_finished;

  // Time at which the end of the flow was received, and the longest idle time
  // of the design's sideband since then
  local realtime end_receive_time;
  local realtime sent_until;
  local realtime longest_pause;

  // Minimum gap between two packets, plus a value of this testbench for the
  // delay through the PHY logic, which the spec doesn't define
  localparam realtime GAP = 40ns;
  localparam realtime OWN_LATENCY = 100ns;

  int unsigned answers_after_end;
  local realtime longest_after_end;
  local realtime longest_pause_seen;

  // Delay of the design's sideband that an injected message fault adds
  local realtime sideband_delay;

  `uvm_component_utils(adjustment_answer_checker)

  covergroup wishes with function sample(bit is_late);
    option.per_instance = 1;
    option.comment = "RECAL-06, wishes of the remote for less drift";
    late: coverpoint is_late;
  endgroup

  covergroup unexpected_messages with function sample(logic [3:0] state, bit is_answered);
    option.per_instance = 1;
    option.comment = "a TX adjust request with no recalibration open";
    came_in: coverpoint state {
      bins mbinit = {2};
      bins mbtrain = {3};
      bins linkinit = {4};
      bins active = {5};
      bins retrain = {6};
    }
    answered: coverpoint is_answered;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    wishes = new();
    unexpected_messages = new();
    unexpected_message_imp = new("unexpected_message_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);

    // Build with injected faults sets it after time 0
    #1ns;
    if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                         sideband_delay))
      sideband_delay = 0;
    forever begin
      @(control_vif.link_state or control_vif.reset);
      unexpected_message_remaining = unexpected_message_pending;
      unexpected_message_pending.delete();
      unexpected_message_end_time = $realtime;
      if (control_vif.reset !== 0 ||
          control_vif.link_state inside {RESET_CODE, TRAINERROR_CODE})
        request_time.delete();
      if (is_open && !is_late &&
          (control_vif.reset !== 0 || control_vif.link_state !== ACTIVE_CODE)) begin
        judge_time();
        left_open++;
        is_late = 1;
      end
    end
  endtask

  virtual function void write(sideband_packet t);
    if (t.direction == SidebandDirectionToRemote) note_pause(t);
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionToRemote) begin
        close(0);
        repair_requests_pending = 0;
        unexpected_message_pending.delete();
        unexpected_message_remaining.delete();
        is_finished = 0;
        end_receive_time = 0;
        request_time.delete();
      end
      return;
    end
    note_flow(t);
    case (t.message)
      SidebandMsgRecalTrackTxAdjustReq: if (t.direction == SidebandDirectionFromRemote) begin
        close(0);
        if (is_finished) repair_requests_pending = 0;
        repair_requests_pending++;
        is_finished = 0;
        end_receive_time = 0;
        is_open = 1;
        pending_since = $realtime;
        is_late = control_vif.link_state !== ACTIVE_CODE;
        came_late += is_late;
      end

      // Remote no longer waits for the response
      SidebandMsgRecalTrackPatternDoneReq:
        if (t.direction == SidebandDirectionFromRemote) begin
          close(0);
          end_receive_time = $realtime;
          longest_pause = 0;
        end
      SidebandMsgRecalTrackPatternDoneResp:
        if (t.direction == SidebandDirectionToRemote) is_finished = 1;
      SidebandMsgRecalTrackTxAdjustResp:
        if (t.direction == SidebandDirectionToRemote) begin
          if (!is_for_unexpected_message(t)) begin
            judge_place(t);
            take_answer(t);
          end
        end
      default: ;
    endcase
  endfunction

  virtual function void write_message(sideband_packet t);
    if (t.message != SidebandMsgRecalTrackTxAdjustReq) return;
    unexpected_message_pending.push_back($realtime);
    unexpected_messages_seen++;
    unexpected_messages.sample(control_vif.link_state, 0);
  endfunction

  // Drops the requests whose response time had expired when this message
  // started
  local function void drop_late(ref realtime message_receive_time[$], input realtime began);
    while (handshake_limit != 0 && message_receive_time.size() > 0 &&
           began - message_receive_time[0] > handshake_limit) void'(
               message_receive_time.pop_front());
  endfunction

  // 1 if this response belongs to the stray request. A request inside a
  // recalibration has priority
  local function bit is_for_unexpected_message(sideband_packet t);
    realtime began = t.start_time - sideband_delay;
    bit is_old;
    drop_late(unexpected_message_remaining, began);
    drop_late(unexpected_message_pending, began);
    is_old = unexpected_message_remaining.size() > 0 && began <= unexpected_message_end_time;
    if (unexpected_message_pending.size() == 0 && !is_old || repair_requests_pending > 0 &&
        !is_finished)
      return 0;
    if (t.message_info[1:0] != TxAdjustStatusNotCompensated)
      `uvm_error("unexpected_req_refused", $sformatf(
          {"expected \"Drift not Compensated\" at most for a wish out of ",
           "place, actual %s"}, t.convert2string()))
    if (is_old) void'(unexpected_message_remaining.pop_front());
    else void'(unexpected_message_pending.pop_front());
    unexpected_messages_answered++;
    unexpected_messages.sample(control_vif.link_state, 1);
    return 1;
  endfunction

  local function void note_flow(sideband_packet t);
    if (t.direction == SidebandDirectionFromRemote && t.message inside {
            SidebandMsgRecalTrackPatternInitReq, SidebandMsgRecalTrackPatternDoneReq}) fork
      judge_flow(t.message);
    join_none
    if (t.direction != SidebandDirectionToRemote) return;
    if (t.message == SidebandMsgRecalTrackPatternInitResp)
      request_time.delete(SidebandMsgRecalTrackPatternInitReq);
    if (t.message == SidebandMsgRecalTrackPatternDoneResp)
      request_time.delete(SidebandMsgRecalTrackPatternDoneReq);
  endfunction

  local task judge_flow(sideband_msg_e message);
    realtime since = $realtime;
    request_time[message] = since;
    requests_judged++;
    #(handshake_limit);
    if (request_time.exists(message) && request_time[message] == since)
      `uvm_error("calibration_answered", $sformatf(
          "expected a response to %s within %0t, actual none", message.name(),
          handshake_limit))
  endtask

  local function void note_pause(sideband_packet t);
    realtime since = sent_until > end_receive_time ? sent_until : end_receive_time;
    realtime pause = t.start_time - sideband_delay - since;
    if (end_receive_time != 0 && pause > longest_pause) longest_pause = pause;
    sent_until = $realtime - sideband_delay;
  endfunction

  local function void judge_place(sideband_packet t);
    realtime behind = end_receive_time == 0 ? 0 :
                      t.start_time - sideband_delay - end_receive_time;
    if (is_finished)
      `uvm_error("resp_before_end_of_state", $sformatf(
          "expected no response to a TX adjust request after %s, actual %s",
          "{RECAL.track pattern done resp}", t.convert2string()))
    else if (repair_requests_pending == 0)
      `uvm_error("one_resp_per_req", $sformatf(
          "expected one last response to each TX adjust request, %s %s",
          "actual one more:", t.convert2string()))
    else if (behind > 0) begin
      answers_after_end++;
      if (behind > longest_after_end) longest_after_end = behind;
      if (longest_pause > GAP + OWN_LATENCY)
        `uvm_error("resp_was_queued", $sformatf(
            {"expected no response once {RECAL.track pattern done req} has arrived, ",
             "but one that waited for others, actual a pause of %0t before it"},
            longest_pause))
      else if (longest_pause > longest_pause_seen)
        longest_pause_seen = longest_pause;
    end
    if (repair_requests_pending > 0 &&
        t.message_info[1:0] != TxAdjustStatusStall) repair_requests_pending--;
  endfunction

  local function void take_answer(sideband_packet t);
    if (!is_open) return;
    if ($realtime - pending_since > longest_answer)
      longest_answer = $realtime - pending_since;
    if (t.message_info[1:0] == TxAdjustStatusStall) begin
      judge_time();
      pending_since = $realtime;
      return;
    end
    judging_log::note(get_name());
    answers_judged++;
    answered_late += is_late;
    close(1);
  endfunction

  local function void close(bit is_answered);
    if (!is_open) return;
    judge_time(is_answered);
    wishes.sample(is_late);
    is_open = 0;
  endfunction

  // Outside of ACTIVE no response is awaited
  local function void judge_time(bit is_answered = 0);
    if (is_late || $realtime - pending_since < handshake_limit) return;
    `uvm_error("adjustment_answered", $sformatf(
        "expected {RECAL.track tx adjust resp} within %0t, actual %s %0t",
        handshake_limit, is_answered ? "one after" : "none in",
        $realtime - pending_since))
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    close(0);
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("adjustment_resps", $sformatf(
        {"%0d responses within %0t, %0d requests arrived outside of ACTIVE and %0d of ",
         "them got one, %0d still open as the design left ACTIVE"},
        answers_judged, longest_answer, came_late, answered_late, left_open),
        UVM_LOW)
    `uvm_info("resps_after_end", $sformatf(
        {"%0d begun up to %0t after the end, with pauses of at most %0t. ",
         "%0d requests for the pattern or its end"},
        answers_after_end, longest_after_end, longest_pause_seen,
        requests_judged), UVM_LOW)
    `uvm_info("unexpected_reqs", $sformatf("%0d, %0d of them with a response",
                                      unexpected_messages_seen, unexpected_messages_answered),
                                          UVM_LOW)
  endfunction
endclass
