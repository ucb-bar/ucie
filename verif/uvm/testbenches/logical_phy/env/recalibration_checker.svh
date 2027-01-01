// Design as the side that calibrates its Receiver at runtime. It sends the
// requests of software, waits for each response, and finishes each flow that it
// started
class recalibration_checker extends uvm_subscriber #(sideband_packet);
  typedef struct {
    realtime from;
    realtime until_then;
  } time_span_s;

  uvm_analysis_imp_event #(layer_event, recalibration_checker) event_imp;

  remote_link_status status;

  virtual control_if control_vif;

  // Minimum time that a TX adjust request may stay without a response
  realtime handshake_limit;

  // Outcomes of the design's flows. A flow that ended with the link isn't
  // checked
  int unsigned flows_checked;
  int unsigned flows_lost_with_link;

  // Spec has no values for these limits. The first is the time from
  // software's pulse to the last bit of the resulting message. The second is
  // the time from a response to its status in the registers, which has to be
  // visible before the next response can arrive
  localparam realtime LONGEST_REACTION = 1us;
  localparam realtime STATUS_TIME = 100ns;

  // For the first request only the time in which the design could send counts.
  // The time stops while another packet of the design is on the wire, and while
  // the PHY owes a response to a request for a power state, which has priority.
  // The spec defines no limit for the packets that may be sent first. These
  // limits are chosen for two alternating sources, each with one packet waiting
  // and one in transmission
  localparam int unsigned OWN_WORDS_AHEAD = 2;
  localparam int unsigned ADAPTER_PACKETS_AHEAD = 4;
  localparam realtime LONGEST_PACKET = 300ns;

  // "It must respond to it within 2 us", so a response blocks no longer than
  // that
  localparam realtime LONGEST_REFUSAL = 2us;
  local time_span_s spans_blocked[$];
  local bit refusal_pending;
  local realtime refusal_pending_since;
  local int unsigned local_words_queued_before;
  local int unsigned adapter_packets_queued_before;
  local int unsigned ends_awaited;
  local realtime longest_local_time;
  local realtime longest_blocked;
  local int unsigned most_local_words;
  local int unsigned most_adapter_packets;

  // Requests of software that haven't been sent in a message yet
  local bit start_requested;
  local bit adjustment_requested;
  local bit [ADJUSTMENT_BITS-1:0] adjustment;

  local bit is_open;
  local bit has_finished;
  local bit is_adjusting;
  local realtime adjusting_since;

  // Time of the last bit of the design's latest request of each kind
  realtime request_time[sideband_msg_e];
  realtime end_request_began;

  // Follows the local RDI. The remote detects an exit from ACTIVE only later
  local bit is_local_side_up;
  local bit must_finish;
  local realtime must_finish_since;

  // Same state from the design's side. A message that has started on the
  // wire stays valid when the remote has left. The next link starts without
  // this state
  local bit has_begun;
  local bit has_end_reason;
  local realtime end_reason_at;

  // Delay of the design's sideband that an injected message fault adds
  local realtime sideband_delay;

  `uvm_component_utils(recalibration_checker)

  covergroup adjustments with function sample(tx_adjust_status_e answer);
    option.per_instance = 1;
    option.comment = "RECAL-03, responses to the design's TX adjust request";
    final_or_stall: coverpoint answer;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
    adjustments = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "software's pins are missing")
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) begin
      is_local_side_up = 0;
      is_adjusting = 0;
    end
    if (t.kind != LayerEventStatusChanged) return;
    is_local_side_up = is_active(t.now.pl_state_sts);
    if (!is_local_side_up && t.now.pl_state_sts != StatusRetrain)
      refusal_pending = 0;
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionToRemote) forget_flow();
    end else if (t.direction == SidebandDirectionToRemote) begin
      note_blocked(t);
      judge_request(t);
    end else begin
      if (t.message inside {SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2}) begin
        refusal_pending = is_local_side_up;
        refusal_pending_since = $realtime;
      end
      take_answer(t);
    end
  endfunction

  // Excludes the delay that an injected fault adds
  local function void note_blocked(sideband_packet t);
    realtime recalibration_end_time = $realtime - sideband_delay;
    if (t.message == SidebandMsgLinkMgmtRdiRspPmnak && refusal_pending) begin
      refusal_pending = 0;
      spans_blocked.push_back('{refusal_pending_since, refused_by(recalibration_end_time)});
    end
    if (!must_finish || t.message == SidebandMsgRecalTrackPatternDoneReq ||
        recalibration_end_time <= must_finish_since) return;
    spans_blocked.push_back('{t.start_time - sideband_delay, recalibration_end_time});
    if (is_message(t.opcode) && t.source[1:0] == 2'(SidebandLayerPhy))
      local_words_queued_before++;
    else adapter_packets_queued_before++;
    if (local_words_queued_before == OWN_WORDS_AHEAD + 1 ||
        adapter_packets_queued_before == ADAPTER_PACKETS_AHEAD + 1)
      `uvm_error("recalibration_end_superseded", $sformatf(
          "expected at most %0d words of the local PHY and %0d packets before %s",
          OWN_WORDS_AHEAD, ADAPTER_PACKETS_AHEAD,
          "{RECAL.track pattern done req}"))
  endfunction

  local function realtime refused_by(realtime recalibration_end_time);
    realtime latest = refusal_pending_since + LONGEST_REFUSAL;
    return recalibration_end_time < latest ? recalibration_end_time : latest;
  endfunction

  // Part of the time since the flow had to end in which the design could act
  local function realtime local_time(realtime until_then);
    time_span_s spans[$] = spans_blocked;
    realtime counted_to = must_finish_since;
    realtime blocked = 0;
    if (refusal_pending)
      spans.push_back('{refusal_pending_since, refused_by(until_then)});
    if (spans.size() > 1) spans.sort(span) with (span.from);
    foreach (spans[i]) begin
      realtime from = spans[i].from > counted_to ? spans[i].from : counted_to;
      realtime over = spans[i].until_then < until_then ? spans[i].until_then :
                                                         until_then;
      if (over <= from) continue;
      blocked += over - from;
      counted_to = over;
    end
    return until_then - must_finish_since - blocked;
  endfunction

  local function void judge_local_time();
    realtime sent_at = $realtime - sideband_delay;
    realtime local_side = local_time(sent_at);
    if (local_side > longest_local_time) longest_local_time = local_side;
    if (sent_at - must_finish_since - local_side > longest_blocked)
      longest_blocked = sent_at - must_finish_since - local_side;
    if (local_words_queued_before > most_local_words) most_local_words = local_words_queued_before;
    if (adapter_packets_queued_before > most_adapter_packets)
      most_adapter_packets = adapter_packets_queued_before;
    if (local_side > LONGEST_REACTION) complain_late(local_side);
  endfunction

  local function void complain_late(realtime local_side);
    `uvm_error("recalibration_completed", $sformatf(
        "expected {RECAL.track pattern done req} within %0t, actual %0t",
        LONGEST_REACTION, local_side))
  endfunction

  // Domain Reset occurred, or the design starts a new training. A reason of
  // the old link doesn't permit a request in the new one
  local function void forget_flow();
    has_begun = 0;
    has_end_reason = 0;
    is_adjusting = 0;
    start_requested = 0;
    adjustment_requested = 0;
    refusal_pending = 0;
  endfunction

  local function void judge_request(sideband_packet t);
    request_time[t.message] = $realtime;
    case (t.message)
      SidebandMsgRecalTrackPatternInitReq: begin
        if (!start_requested) complain("a start by software before", t);
        start_requested = 0;
        is_open = 1;
        has_begun = 1;
        has_end_reason = 0;
        has_finished = 0;
      end
      SidebandMsgRecalTrackTxAdjustReq: begin
        if (!adjustment_requested || !status.has_runtime_adjustment())
          complain("both sides to adjust and software to want it before", t);
        else if (t.message_info != 16'(adjustment))
          complain($sformatf("the value %03h of software in", adjustment), t);
        adjustment_requested = 0;
        is_adjusting = 1;
        adjusting_since = $realtime;
      end
      SidebandMsgRecalTrackPatternDoneReq: begin
        if (!(has_end_reason &&
              end_reason_at <= t.start_time - sideband_delay) &&
            !has_wait_expired(t.start_time) && is_local_side_up)
          complain("software or a final response to end the flow before", t);
        end_request_began = t.start_time;
        if (must_finish) judge_local_time();
        must_finish = 0;
        has_end_reason = 0;
        has_finished = 1;
        is_adjusting = 0;
      end
      default: ;
    endcase
  endfunction

  // Each Stall restarts the time
  local function bit has_wait_expired(realtime until_then);
    return is_adjusting && until_then >= adjusting_since + handshake_limit;
  endfunction

  local function void complain(string wanted, sideband_packet t);
    `uvm_error("recalibration_as_requested", $sformatf(
        "expected %s %s, actual info %04h", wanted, t.message.name(),
        t.message_info))
  endfunction

  local function void take_answer(sideband_packet t);
    case (t.message)
      SidebandMsgRecalTrackTxAdjustResp: begin
        tx_adjust_status_e answer =
            tx_adjust_status_e'(t.message_info[1:0]);
        if (!is_adjusting) return;
        adjustments.sample(answer);
        fork
          judge_status(answer);
        join_none
        adjusting_since = $realtime;
        if (answer == TxAdjustStatusStall) return;
        is_adjusting = 0;
        note_end();
      end
      SidebandMsgRecalTrackPatternDoneResp: begin
        if (is_open) begin
          judging_log::note(get_name());
          flows_checked++;
        end
        is_open = 0;
      end
      default: ;
    endcase
  endfunction

  // Flow ends once, so a Retrain between the request and its response
  // requires no second request
  local function void note_end();
    if (has_begun && !has_finished && !has_end_reason) begin
      has_end_reason = 1;
      end_reason_at = $realtime;
    end
    if (!is_open || has_finished || must_finish) return;
    must_finish = 1;
    must_finish_since = $realtime;
    spans_blocked.delete();
    local_words_queued_before = 0;
    adapter_packets_queued_before = 0;
    ends_awaited++;
    fork
      judge_end();
    join_none
  endfunction

  // End of a flow is mandatory, so it can't be omitted. A packet is
  // reported at its last bit, so a packet on the wire at the deadline is waited
  // for
  local task judge_end();
    int unsigned number = ends_awaited;
    realtime deadline = must_finish_since + LONGEST_REACTION;
    realtime left;
    do begin
      fork
        begin
          fork
            wait (!must_finish || ends_awaited != number);
            #(deadline + sideband_delay + LONGEST_PACKET - $realtime);
          join_any
          disable fork;
        end
      join
      if (!must_finish || ends_awaited != number) return;
      left = LONGEST_REACTION - local_time(deadline);
      deadline += left;
    end while (left > 1ps);
    `uvm_error("recalibration_completed", $sformatf(
        "expected {RECAL.track pattern done req} within %0t, actual none",
        LONGEST_REACTION))
  endtask

  // Domain Reset also clears the response
  local task judge_status(tx_adjust_status_e answer);
    bit was_reset;
    fork
      begin
        fork
          begin
            wait (control_vif.reset === 1);
            was_reset = 1;
          end
          #(STATUS_TIME);
        join_any
        disable fork;
      end
    join
    @(control_vif.cb);
    if (was_reset || control_vif.reset !== 0) return;
    if (control_vif.cb.recal_last_status !== answer)
      `uvm_error("recalibration_status", $sformatf(
          "expected software to read %s, actual 0b%02b", answer.name(),
          control_vif.cb.recal_last_status))
  endtask

  virtual task run_phase(uvm_phase phase);
    training_state_e last_state = status.state;

    // Build with injected faults sets it after time 0
    #1ns;
    if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                         sideband_delay))
      sideband_delay = 0;
    forever begin
      @(control_vif.cb);
      if (control_vif.cb.reset !== 0) begin
        flows_lost_with_link += is_open;
        is_open = 0;
        must_finish = 0;
        forget_flow();
        continue;
      end
      if (control_vif.cb.recal_start) start_requested = 1;
      if (control_vif.cb.recal_adjust) begin
        adjustment_requested = 1;
        adjustment = control_vif.cb.recal_adjustment;
      end
      if (control_vif.cb.recal_finish) note_end();
      if (last_state == StateActive && status.state == StatePhyRetrain) note_end();

      // Remote may pass through TRAINERROR between two clocks
      if (status.state inside {StateTrainError, StateReset}) begin
        flows_lost_with_link += is_open;
        is_open = 0;
        must_finish = 0;
      end
      last_state = status.state;
    end
  endtask

  // Called by the tests that target these flows
  function void expect_a_finished_flow();
    if (flows_checked == 0)
      `uvm_error("recalibration_checked", $sformatf(
          "expected a finished flow, actual none and %0d that ended with %s",
          flows_lost_with_link, "their link"))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("recalibrations_summary", $sformatf(
        "%0d flows of the design finished, %0d ended with their link",
        flows_checked, flows_lost_with_link), UVM_LOW)
    `uvm_info("recalibration_end_before_req", $sformatf(
        {"longest own time %0t, longest blocked %0t, at most %0d words of the local ",
         "PHY and %0d packets of the local Adapter before it"}, longest_local_time,
        longest_blocked, most_local_words, most_adapter_packets), UVM_LOW)
  endfunction
endclass
