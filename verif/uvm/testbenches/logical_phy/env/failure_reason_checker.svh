// Training may fail only for a reason that is visible on the wires or at the
// pins. The next training starts automatically, so a design that ended a
// training without a reason would look the same as in any test in which
// trainings may fail
class failure_reason_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_event #(layer_event, failure_reason_checker) event_imp;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] MBINIT_CODE = 2;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // Message counts once it is complete, and a pin may be a few clocks off
  localparam realtime SLACK = 100ns;

  // TCKP, TCKN and Track
  localparam int unsigned CLOCK_LANES = 3;
  localparam int unsigned VALID_PASS_BIT = 5;

  typedef enum int {
    FailureReasonRemoteReq, FailureReasonAdapterReq, FailureReasonSoftwareReq,
        FailureReasonRdiLinkError, FailureReasonStateTimeout,
    FailureReasonRespTimeout, FailureReasonFatalPacket, FailureReasonRecalibrationUnanswered,
        FailureReasonClockLaneFailed,
    FailureReasonValidLaneFailed, FailureReasonLaneOrderNotFound, FailureReasonNoWidthAvailable,
        FailureReasonNoSpeedAvailable,

    // Implementation decides on the next two
    FailureReasonParameterMismatch, FailureReasonTunerFailed,

    // Local Adapter left pl_clk_req or pl_stallreq without an
    // acknowledgment
    FailureReasonClkReqTimeout, FailureReasonStallReqTimeout
  } failure_reason_e;

  // Time from an event at a pin to the end request on the wires. This is a
  // tolerance of the testbench and not a rule for the design, because the spec
  // defines no value. Requests and responses for the same event are sent one
  // after the other, so up to four packets with data may precede the request,
  // each with 32 UI of low after both halves. These are UI of the sideband
  // clock, so the rate of the Link has no influence
  localparam realtime SIDEBAND_UI = 1.25ns;
  localparam realtime LONGEST_ESCALATION = 4 * 2 * (64 + 32) * SIDEBAND_UI;
  local realtime event_at[failure_reason_e];

  // Maximum delay of a failure that has no other reason
  local realtime longest_escalation;
  local realtime this_escalation;

  remote_link_status status;

  // Lane order is tested a second time with reversed Lanes
  localparam int unsigned ORDERS = 2;
  local int unsigned orders_failed;

  // 1 if the last test of LINKSPEED leaves no usable width, so fewer Lanes
  // wouldn't be sufficient either
  local bit has_no_width;

  realtime residency_limit;
  realtime handshake_limit;

  // Starts at the last bit of the design's request. "All sideband requests that
  // expect a response have an 8ms timeout", and only for the TX adjust request
  // "the 8-ms timeout is not an error condition, and does not take RDI to
  // LinkError". So a TX adjust request must never be a reason here
  local realtime recalibration_request_time;

  // Message that began before a reset belongs to the old link, even if its
  // last bit is sampled during the reset or later
  local realtime reset_time;

  // "All timeout values specified are -0% and +50%". An older request is no
  // longer a reason
  localparam real LATEST_SHARE = 1.5;

  adapter_edge_watch adapter_edges;

  // Report of one of these isn't a reason
  done_copy_checker done_copies;
  undue_message_checker messages_not_due;

  // 1 if an Adapter that didn't respond was the only reason for the last
  // failure
  bit is_adapter_alone;

  bit has_adapter_request_as_well;
  realtime judged_at;
  remote_choices choices;

  int unsigned failures_judged;
  local int unsigned reasons[failure_reason_e];

  // Reasons that occurred in this training
  local bit has_reason[failure_reason_e];
  local bit is_end_requested;
  local realtime remote_request_time;
  local realtime entered_at;
  local training_state_e step;
  local logic [3:0] state;
  local virtual control_if control_vif;
  local virtual rdi_if rdi_vif;

  // Remote's response in this training had parameters that the design can't
  // operate with
  local bit has_mismatched_response;

  `uvm_component_utils(failure_reason_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      watch_adapter();
      forever begin
        @(control_vif.link_state or control_vif.training_step);
        if (control_vif.link_state === TRAINERROR_CODE) begin
          if (state != TRAINERROR_CODE) judge();
          state = TRAINERROR_CODE;
          continue;
        end
        if (control_vif.link_state inside {RESET_CODE, SBINIT_CODE})
          is_end_requested = 0;
        if (is_end_requested) continue;

        // New training requires new reasons, and so does a link that is up
        if (control_vif.link_state !== state &&
            control_vif.link_state inside {RESET_CODE, SBINIT_CODE, ACTIVE_CODE})
          has_reason.delete();
        state = control_vif.link_state;
        step = training_state_e'(control_vif.training_step);
        entered_at = $realtime;
      end
      forever begin
        @(posedge control_vif.reset);
        reset_time = $realtime;
        forget();
      end

      // These pins may glitch between two clocks
      forever begin
        @(control_vif.cb);

        // `adapter_edges` processes the same edge first
        uvm_wait_for_nba_region();
        if (is_end_requested) continue;

        // Counts only with the link up, which includes a Retrain. In a first
        // training Start has no effect
        if (control_vif.cb.has_new_start === 1 &&
            (state == ACTIVE_CODE ||
             rdi_vif.monitor_cb.pins.pl_state_sts === StatusRetrain))
          has_reason[FailureReasonSoftwareReq] = 1;
        if (control_vif.cb.sideband_timeout_event === 1) note_event(FailureReasonRespTimeout);
        if (control_vif.cb.has_fatal_packet === 1 &&
            !adapter_edges.explains_report())
          note_event(FailureReasonFatalPacket);

        // Only the selected source counts
        if (control_vif.cb.tuner_fail === 1 && control_vif.cb.tuner_is_active === 1 ||
            control_vif.cb.software_fail === 1 &&
            control_vif.cb.software_is_active === 1)
          note_event(FailureReasonTunerFailed);
      end
    join
  endtask

  // Design enters LinkError for an Adapter that doesn't respond
  local task watch_adapter();
    bit was_in_linkerror;
    forever begin
      bit is_in_linkerror;
      @(control_vif.cb);
      uvm_wait_for_nba_region();
      is_in_linkerror = control_vif.cb.reset === 0 &&
                        rdi_vif.monitor_cb.pins.pl_state_sts === StatusLinkError;
      if (is_in_linkerror && !was_in_linkerror && !is_end_requested)
        note_late_adapter();
      was_in_linkerror = is_in_linkerror;
    end
  endtask

  local function void note_late_adapter();
    if (adapter_edges.has_ended_link(adapter_edge_watch::HandshakeEdgeClock))
      note_event(FailureReasonClkReqTimeout);
    if (adapter_edges.has_ended_link(adapter_edge_watch::HandshakeEdgeStall))
      note_event(FailureReasonStallReqTimeout);
  endfunction

  local function void note_event(failure_reason_e reason);
    event_at[reason] = $realtime;
  endfunction

  local function void follow_recalibration(sideband_packet t);
    if (t.direction == SidebandDirectionToRemote &&
        t.message inside {SidebandMsgRecalTrackPatternInitReq,
                          SidebandMsgRecalTrackPatternDoneReq})
      recalibration_request_time = $realtime;
    if (t.direction == SidebandDirectionFromRemote &&
        t.message inside {SidebandMsgRecalTrackPatternInitResp,
                          SidebandMsgRecalTrackPatternDoneResp})
      recalibration_request_time = 0;
  endfunction

  // 1 if the design's request has no response and its time since the last bit
  // is within the range allowed for a timeout
  function bit has_recalibration_run_out(realtime at,
                                         realtime escalation = 0);
    return recalibration_request_time != 0 && handshake_limit != 0 &&
           at - recalibration_request_time inside {
               [handshake_limit : LATEST_SHARE * handshake_limit + escalation]};
  endfunction

  local function void forget();
    recalibration_request_time = 0;
    has_mismatched_response = 0;
    has_reason.delete();
    event_at.delete();
    is_end_requested = 0;
    state = RESET_CODE;
  endfunction

  virtual function void write_event(layer_event t);

    // Event after the design's own request can't be the reason for that
    // request
    if (is_end_requested) return;
    if (t.now.lp_linkerror === 1 ||
        t.now.lp_state_req inside {RequestLinkReset,
                                   RequestDisabled})
      has_reason[FailureReasonAdapterReq] = 1;
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern || t.start_time < reset_time) return;
    follow_recalibration(t);
    if (t.direction == SidebandDirectionFromRemote &&
        t.message == SidebandMsgMbInitParamConfigurationResp)
      has_mismatched_response = choices.answers_parameter_mismatch;
    if (t.direction == SidebandDirectionFromRemote && t.message inside {
          SidebandMsgTrainErrorEntryReq, SidebandMsgLinkMgmtRdiReqLinkError,
          SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable} &&
        !is_end_requested) begin
      // First request counts, because a second one may cross the design's
      // request
      if (!has_reason.exists(FailureReasonRemoteReq)) remote_request_time = $realtime;
      has_reason[FailureReasonRemoteReq] = 1;
    end

    // Remote's request after the design's {Req.LinkError} is only the
    // reaction to it
    if (t.direction == SidebandDirectionToRemote &&
        t.message inside {SidebandMsgTrainErrorEntryReq, SidebandMsgLinkMgmtRdiReqLinkError} &&
        !is_end_requested && state != TRAINERROR_CODE) begin
      note_time(t.start_time);
      is_end_requested = 1;

      // Request that crossed the design's request on the wire can't be the
      // reason for it
      if (has_reason.exists(FailureReasonRemoteReq) && remote_request_time > t.start_time)
        has_reason.delete(FailureReasonRemoteReq);
    end
    if (!is_end_requested) note_result(t);
  endfunction

  // Failing Lanes end a training only if the link can't continue without them.
  // The width is reduced first, then the rate
  local function void note_result(sideband_packet t);
    bit is_ours = t.direction == SidebandDirectionToRemote;
    case (t.message)
      SidebandMsgMbInitRepairClkResultResp:
        if (t.message_info[CLOCK_LANES-1:0] != '1)
          has_reason[FailureReasonClockLaneFailed] = 1;

      // Receiver of the result has to end the training
      SidebandMsgMbInitRepairValResultResp:
        if (!is_ours && !t.message_info[0]) has_reason[FailureReasonValidLaneFailed] = 1;
      SidebandMsgMbInitReversalMbInitReq: if (is_ours) orders_failed = 0;
      SidebandMsgMbInitReversalMbResultResp: if (!is_ours) note_order(t);
      SidebandMsgMbInitRepairMbApplyDegradeReq, SidebandMsgMbTrainRepairApplyDegradeReq:
        if (t.message_info[2:0] == 0 || has_undefined_width(t, status.is_x8()))
          has_reason[FailureReasonNoWidthAvailable] = 1;
      SidebandMsgTxInitDToCResultsResp:
        if (!is_ours) has_no_width = !t.message_info[VALID_PASS_BIT] ||
            map_of_working_lanes(
                t.data[DATA_LANES-1:0] & lanes_of(status.receive_map),
                status.remote_transmit_map, status.is_x8()) == LaneMapNone;
      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq:
        if (!is_ours || has_no_width) note_speed();
      SidebandMsgPhyRetrainRetrainStartResp:
        if (t.message_info[2:0] == RetrainEncodingSpeedIdle) note_speed();
      default: ;
    endcase
  endfunction

  // Half of the Lanes isn't a majority
  local function void note_order(sideband_packet t);
    lane_set_t lanes = lanes_of(status.receive_map) &
                       lanes_of(status.remote_transmit_map);
    if (2 * $countones(t.data[DATA_LANES-1:0] & lanes) > $countones(lanes))
      return;
    orders_failed++;
    if (orders_failed == ORDERS) has_reason[FailureReasonLaneOrderNotFound] = 1;
  endfunction

  local function void note_speed();
    if (status.rate == DataRate4Gt) has_reason[FailureReasonNoSpeedAvailable] = 1;
  endfunction

  // Message that is only logged doesn't end the training, so a real end has
  // to follow soon
  local function void note_time(realtime ended_at);
    this_escalation = 0;
    foreach (event_at[reason])
      if (ended_at - event_at[reason] <= LONGEST_ESCALATION &&
          !(reason == FailureReasonFatalPacket &&
            (done_copies.explains(event_at[reason]) ||
             messages_not_due.explains(event_at[reason])))) begin
        has_reason[reason] = 1;
        this_escalation = ended_at - event_at[reason];
      end
    if (has_recalibration_run_out(ended_at, LONGEST_ESCALATION))
      has_reason[FailureReasonRecalibrationUnanswered] = 1;
    if (state != ACTIVE_CODE &&
        ended_at - entered_at >= residency_limit - SLACK)
      has_reason[FailureReasonStateTimeout] = 1;
  endfunction

  local function void note_adapter_alone();
    bit is_late = has_reason.exists(FailureReasonClkReqTimeout) ||
                  has_reason.exists(FailureReasonStallReqTimeout);
    bit has_requested = has_reason.exists(FailureReasonAdapterReq);
    foreach (has_reason[r])
      if (!(r inside {FailureReasonClkReqTimeout, FailureReasonStallReqTimeout,
          FailureReasonAdapterReq}))
        is_late = 0;
    is_adapter_alone = is_late && !has_requested;
    has_adapter_request_as_well = is_late && has_requested;
  endfunction

  local function void judge();
    string found;

    // SBINIT ends one cycle after LinkError, before that cycle is sampled
    if (!is_end_requested && control_vif.reset === 0 &&
        rdi_vif.pl_state_sts === StatusLinkError)
      note_late_adapter();
    if (!is_end_requested) note_time($realtime);

    // Parameters are checked only in this step
    if (has_mismatched_response && state == MBINIT_CODE && step == StateMbInitParam)
      has_reason[FailureReasonParameterMismatch] = 1;

    // Design may already be in RESET when RDI enters LinkError after a slow
    // stall. The design has to stay in TRAINERROR while RDI is in LinkError
    if (state == RESET_CODE && rdi_vif.pl_state_sts === StatusLinkError)
      has_reason[FailureReasonRdiLinkError] = 1;
    if (has_reason.size() == 1 && this_escalation > longest_escalation)
      longest_escalation = this_escalation;
    note_adapter_alone();
    judged_at = $realtime;
    judging_log::note(get_name());
    failures_judged++;
    foreach (has_reason[r]) begin
      reasons[r]++;
      found = {found, " ", r.name()};
    end
    `uvm_info("training_failure_cause", $sformatf("in state %0d after %0t:%s", state,
                                   $realtime - entered_at, found), UVM_LOW)
    if (has_reason.size() == 0)
      `uvm_error("failure_has_reason", $sformatf(
          "expected a reason for the end of state %0d after %0t, actual none",
          state, $realtime - entered_at))
    has_reason.delete();
    has_mismatched_response = 0;
    is_end_requested = 0;
    recalibration_request_time = 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    string line;
    super.report_phase(phase);
    foreach (reasons[r])
      line = {line, $sformatf(" %s %0d", r.name(), reasons[r])};
    `uvm_info("failure_reasons_summary", $sformatf("%0d failures checked:%s",
                                           failures_judged, line), UVM_LOW)
    `uvm_info("longest_escalation_summary", $sformatf(
        "%0t from an event to the end, with %0t allowed", longest_escalation,
        LONGEST_ESCALATION), UVM_LOW)
  endfunction
endclass
