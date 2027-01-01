`uvm_analysis_imp_decl(_packet)
`uvm_analysis_imp_decl(_event)
`uvm_analysis_imp_decl(_state)
`uvm_analysis_imp_decl(_fault)
`uvm_analysis_imp_decl(_lanes)
`uvm_analysis_imp_decl(_wire)

// Checks how the design ends a training that makes no progress. The time limit
// of a state starts when the remote enters it, because both sides enter on the
// same messages
class training_end_checker extends uvm_component;
  uvm_analysis_imp_packet #(sideband_packet, training_end_checker) packet_imp;

  // Every packet on the wire, including packets that the design ignores
  uvm_analysis_imp_wire #(sideband_packet, training_end_checker) wire_imp;
  uvm_analysis_imp_event #(layer_event, training_end_checker) event_imp;
  uvm_analysis_imp_state #(training_state_e, training_end_checker) state_imp;
  uvm_analysis_imp_fault #(message_spoiler, training_end_checker) fault_imp;
  uvm_analysis_imp_lanes #(mainband_slice, training_end_checker) lanes_imp;

  // From the registers of the testbench. The spec allows a timeout of up to 1.5
  // times the nominal value
  realtime residency_limit;

  // The same for a response to the request that ends a training
  realtime handshake_limit;
  localparam real LATEST_SHARE = 1.5;

  localparam realtime PACKET_TIME = 80ns;
  localparam realtime LONGEST_PACKET =
      (remote_choices::HEADER_GAP_MOST + 128) * 1.25ns;

  // One message in transmission with the low time after it, and one more
  // message before it. pause_checker checks the timeout pin to the exact cycle
  localparam realtime SLACK = 2 * (128 + 32) * 1.25ns;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] MBINIT_CODE = 2;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // After the last bit of SBINIT's last message the design needs up to 11.2 ns
  // to show the next state, for the crossing from the sideband clock and the
  // delay through the queue. SBINIT_WAY_OUT logs the longest time
  localparam realtime SBINIT_WAY_OUT = 20ns;

  // Number of trainings that the local Adapter caused to fail
  int unsigned trainings_failed;
  bit may_fail_trainings;

  // Number of links and trainings that ended in TRAINERROR, regardless of the
  // requesting side. While the design stays in LinkError the remote may time
  // out in SBINIT, which isn't counted
  int unsigned links_ended;
  local training_state_e remote_state;

  int unsigned timeouts_judged;
  int unsigned early_ends;
  int unsigned answers_judged;
  int unsigned releases_judged;

  // Set while only the design is in a state, so that it has to time out
  local message_spoiler starving;

  local bit is_in_sbinit;
  local realtime sbinit_start;
  local realtime sbinit_end;
  local realtime longest_way_out;

  // Last state of the design other than TRAINERROR
  local logic [3:0] last_state;
  local bit received_done_request;
  local bit received_done_response;
  local bit is_done_open;

  // Design has entered MBINIT, and its {SBINIT done resp} isn't sent yet
  local bit has_answered_done;

  // Design sent a response before any request arrived, which doesn't count
  // as the response to a later request
  local bit has_no_pending_response;
  local realtime done_request_time;
  local realtime longest_done_answer;
  local bit done_response_pending;

  // Delay of the design's sideband that an injected message fault adds
  local realtime sideband_delay;
  int unsigned done_answers_judged;
  local bit is_training;

  local realtime last_received;
  local realtime last_began;

  // Design's own request to end the training has no response yet
  local bit is_asking;
  local realtime request_time;

  // Design's Transmitters were enabled at its request, and it releases them
  // with the transition to TRAINERROR. The pins of RDI may have shown the end
  // long before
  local bit drives_lanes;
  local bit waits_with_lanes;

  // Remote responded or requested the end itself, which also ends the wait
  local bit has_received_end;

  // Design may have continued to MBTRAIN.TXSELFCAL, which also releases all
  // Lanes. In that state the Lanes don't show the end
  local bit may_calibrate;
  int unsigned waits_not_judged;

  // Arrival time of each request of the remote that still needs a response. The
  // response is also required in TRAINERROR, as long as the design's sideband
  // transfers packets. This starts with the first message of SBINIT and ends in
  // RESET
  local realtime end_request_times[$];
  local bit carries_packets;
  local virtual control_if control_vif;

  // Design ended the link or a training without a request of the remote and
  // still has to inform the remote. The pins may show the end before the
  // request is on the wire
  local bit response_due_for_request;
  local realtime decided_at;

  // Remote takes RDI down, so the remote ends the link
  local bit is_ended_by_remote;

  int unsigned requests_pending;

  `uvm_component_utils(training_end_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    wire_imp = new("wire_imp", this);
    event_imp = new("event_imp", this);
    state_imp = new("state_imp", this);
    fault_imp = new("fault_imp", this);
    lanes_imp = new("lanes_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    bit was_in_sbinit;

    // Build with injected faults sets it after time 0
    #1ns;
    if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                         sideband_delay))
      sideband_delay = 0;
    forever begin
      @(control_vif.link_state);
      if (last_state === SBINIT_CODE && !is_in_sbinit &&
          control_vif.link_state === MBINIT_CODE &&
          $realtime - sbinit_end > longest_way_out)
        longest_way_out = $realtime - sbinit_end;
      if (was_in_sbinit && control_vif.link_state !== SBINIT_CODE &&
          control_vif.reset === 0)
        judge_done_answer(control_vif.link_state === MBINIT_CODE);
      was_in_sbinit = control_vif.link_state === SBINIT_CODE;
      if (control_vif.link_state !== TRAINERROR_CODE)
        last_state = control_vif.link_state;

      // Status shows this from any state, regardless of the Lanes
      if (control_vif.link_state === TRAINERROR_CODE && is_asking &&
          !has_received_end && end_request_times.size() == 0)
        judge_wait("end_req_without_resp", request_time, handshake_limit);
      if (control_vif.link_state === RESET_CODE) leave_link();
    end
  endtask

  // "If this message is received successfully, UCIe Module Partner responds
  // with {SBINIT done resp}". Only a design that has sent it enters MBINIT. A
  // design whose training ends in SBINIT had time for the response unless the
  // request was the last received message. Whether the remote is still active
  // doesn't matter
  local function void judge_done_answer(bit continues);
    bit has_answered = has_answered_done ||
                       has_no_pending_response && !is_done_open;
    if (!continues && !is_done_open) return;
    judging_log::note(get_name());
    done_answers_judged++;
    done_response_pending = !has_answered &&
                       (continues || $realtime - done_request_time > SLACK);
    if (done_response_pending) fork
      begin
        #(SLACK + sideband_delay);
        if (done_response_pending)
          `uvm_error("done_is_answered", $sformatf(
              "expected {SBINIT done resp} in SBINIT, actual none %s",
              continues ? "before MBINIT" : "until it ended"))
        done_response_pending = 0;
      end
    join_none
  endfunction

  // Design may already have left the state when a request arrives directly
  // before that time
  local function void leave_link();
    carries_packets = 0;

    // Remainder of a pattern may have looked like a new SBINIT
    is_in_sbinit = 0;
    if (end_request_times.size() > 0 && $realtime - end_request_times[0] > SLACK + sideband_delay)
      report_no_answer();
    end_request_times.delete();
  endfunction

  local function void report_no_answer();
    `uvm_error("end_answered",
               "expected a response to {TRAINERROR Entry req}")
  endfunction

  virtual function void write_fault(message_spoiler t);
    if (t.withholds_credits_from_remote()) starving = t;
  endfunction

  virtual function void write_state(training_state_e t);
    training_state_e last = remote_state;
    remote_state = t;
    if (t != StateTrainError) return;
    if (!(last inside {StateReset, StateSbInit})) links_ended++;
    if (starving != null)
      `uvm_error("timeout_seen", $sformatf(
          "expected the design to give up in %s before the remote does",
          starving.state.name()))
    starving = null;
  endfunction

  virtual function void write_wire(sideband_packet t);
    if (t.is_clock_pattern || t.direction == SidebandDirectionToRemote) return;
    last_began = t.start_time;
    last_received = $realtime;
  endfunction

  // Of the remote's messages only those that the design may rely on are
  // received here, so an unrequested response neither ends a wait nor removes a
  // request
  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionToRemote && !is_in_sbinit) enter_sbinit();
      return;
    end
    if (t.direction == SidebandDirectionToRemote) begin
      carries_packets = 1;
      note_design(t.message);
    end
    else begin
      note_remote(t.message);
      if (t.message == SidebandMsgPhyRetrainRetrainStartResp)
        may_calibrate = retrain_encoding_e'(t.message_info[2:0]) ==
                        RetrainEncodingTxSelfCal;
    end

    // Last messages of SBINIT may still be sent after the design left it
    // for TRAINERROR, and they don't start a training in that case
    if (is_in_sbinit && received_done_request && received_done_response &&
        control_vif.link_state !== TRAINERROR_CODE) begin
      is_in_sbinit = 0;
      sbinit_end = $realtime;
      is_training = 1;
      received_done_request = 0;
      received_done_response = 0;
    end
  endfunction

  local function void enter_sbinit();
    judge_request();
    waits_with_lanes = 0;
    has_received_end = 0;
    is_ended_by_remote = 0;
    is_in_sbinit = 1;
    may_calibrate = 0;
    is_training = 0;
    is_asking = 0;
    end_request_times.delete();
    carries_packets = 0;
    sbinit_start = $realtime;
    received_done_request = 0;
    received_done_response = 0;
    is_done_open = 0;
    has_answered_done = 0;
    has_no_pending_response = 0;
    done_response_pending = 0;
  endfunction

  // Design leaves SBINIT once it has responded to the remote's done request
  // and has received the response to its own
  local function void note_design(sideband_msg_e message);
    case (message)
      SidebandMsgSbInitDoneResp: begin
        // Several requests that wait at the same time get one response
        if (!is_done_open)
          `uvm_error("done_answered_once",
                     "expected one response to {SBINIT done req}, actual another")
        if (is_done_open && $realtime - done_request_time > longest_done_answer)
          longest_done_answer = $realtime - done_request_time;
        if (is_done_open) has_answered_done = 1;
        else has_no_pending_response = 1;
        is_done_open = 0;
        received_done_request = 1;
        done_response_pending = 0;
      end
      SidebandMsgTrainErrorEntryReq: begin
        if (is_in_sbinit)
          `uvm_error("no_handshake_from_sbinit",
                     "expected SBINIT to end without a request, actual one")
        if (starving != null) judge_timeout(starving.state_start);
        response_due_for_request = 0;

        // Time limit of the response starts at the first request
        if (!is_asking) request_time = $realtime;
        is_asking = 1;
        waits_with_lanes = drives_lanes && !has_received_end;
      end
      SidebandMsgTrainErrorEntryResp: begin
        if (end_request_times.size() > 0) begin
          judging_log::note(get_name());
          answers_judged++;
          void'(end_request_times.pop_front());
        end
        is_asking = 0;
        is_training = 0;
      end
      default: ;
    endcase
  endfunction

  virtual function void write_lanes(mainband_slice t);
    drives_lanes = t.drives != 0;

    // Next training step can enable the Transmitters while the design waits
    if (drives_lanes && is_asking && !has_received_end) waits_with_lanes = 1;
    if (drives_lanes || !waits_with_lanes) return;

    // No response is due after a Domain Reset, which releases the Lanes before
    // RDI's clock shows the reset. The next request starts a separate wait, so
    // it is checked again regardless of the gap
    if (control_vif.reset !== 0) begin
      waits_with_lanes = 0;
      return;
    end
    if (may_calibrate) begin
      waits_with_lanes = 0;
      waits_not_judged++;
      return;
    end
    judge_wait("end_req_without_resp", request_time, handshake_limit);
    waits_with_lanes = 0;
  endfunction

  local function void note_remote(sideband_msg_e message);
    if (message inside {SidebandMsgMbTrainRepairEndResp, SidebandMsgMbTrainSpeedIdleDoneResp})
      may_calibrate = 1;
    if (message == SidebandMsgMbTrainTxSelfCalDoneResp) may_calibrate = 0;
    if (message == SidebandMsgTrainErrorEntryResp && waits_with_lanes) await_release();
    if (message inside {SidebandMsgTrainErrorEntryReq, SidebandMsgTrainErrorEntryResp}) begin
      waits_with_lanes = 0;
      has_received_end = 1;
    end
    case (message)
      SidebandMsgSbInitDoneReq: begin
        if (!is_done_open) done_request_time = $realtime;
        is_done_open = 1;
      end
      SidebandMsgSbInitDoneResp: received_done_response = 1;
      SidebandMsgLinkMgmtRdiReqLinkError, SidebandMsgLinkMgmtRdiReqLinkReset,
      SidebandMsgLinkMgmtRdiReqDisable: is_ended_by_remote = is_training;
      SidebandMsgTrainErrorEntryReq: begin
        // Only a request that was in transmission before the design's decision
        // has priority
        if ($realtime - PACKET_TIME <= decided_at) response_due_for_request = 0;
        if (carries_packets && control_vif.link_state !== RESET_CODE)
          await_answer();
      end
      SidebandMsgTrainErrorEntryResp: begin
        is_asking = 0;
        is_training = 0;
      end
      default: ;
    endcase
  endfunction

  // After a lost message a remote sends messages that the design can't expect
  // in this state, and the spec doesn't require the design to wait after that.
  // Without such a message directly before it, an early end has no reason. The
  // header of a message with data may cause the end before the data has arrived
  local function void judge_timeout(realtime start);
    sideband_msg_e lost = starving.struck_message;
    if (!starving.stays_in_place() &&
        $realtime - start < residency_limit - SLACK)
      fork
        judge_early_end(start, lost);
      join_none
    else judge_wait("state_timeout_expired", start, residency_limit, SLACK);
    starving = null;
  endfunction

  local task judge_early_end(realtime start, sideband_msg_e lost);
    realtime ended_at = $realtime;
    if (ended_at - last_received >= SLACK) begin
      #(LONGEST_PACKET);
      if (last_began >= ended_at || last_received <= ended_at) begin
        `uvm_error("state_timeout_expired", $sformatf(
            "expected %0t at least without a message, actual %0t",
            residency_limit, ended_at - start))
        return;
      end
    end
    early_ends++;
    `uvm_info("early_end_of_state", $sformatf("%s after %0t", lost.name(),
                                     ended_at - start), UVM_LOW)
  endtask

  // Remote may enter a state one message before or after the design. The
  // time limit of a response starts at the last bit of the design's request,
  // which is visible at the pins, so that limit has no tolerance
  local function void judge_wait(string rule_id, realtime start,
                                 realtime limit, realtime slack = 0);
    realtime waited = $realtime - start;
    judging_log::note(get_name());
    timeouts_judged++;
    if (waited < limit - slack ||
        waited > limit * LATEST_SHARE + slack)
      `uvm_error(rule_id, $sformatf("expected %0t to %0t, actual %0t",
                                    limit, limit * LATEST_SHARE, waited))
  endfunction

  // Response ends the wait, so the Transmitters are disabled with the
  // response and not at the end of the time limit
  local function void await_release();
    judging_log::note(get_name());
    releases_judged++;
    fork
      begin
        realtime answered_at = $realtime;
        #(SLACK);
        if (drives_lanes)
          `uvm_error("state_ends_on_resp", $sformatf(
              "expected TRAINERROR after the response at %0t, actual Lanes on",
              answered_at))
      end
    join_none
  endfunction

  local function void await_answer();
    end_request_times.push_back($realtime);
    fork
      begin
        realtime request_time = $realtime;
        #(residency_limit);
        if (end_request_times.size() > 0 && end_request_times[0] <= request_time) begin
          report_no_answer();
          void'(end_request_times.pop_front());
        end
      end
    join_none
  endfunction

  local function void note_failure();
    trainings_failed++;
    if (!may_fail_trainings)
      `uvm_error("training_succeeds",
                 "expected the link to stay up or come up, actual LinkError")
  endfunction

  // Each end requires a request unless the remote requested it first. From
  // SBINIT and RESET no request is sent
  local function void delay_request();
    if (!is_training || is_asking || end_request_times.size() > 0 ||
        is_ended_by_remote || response_due_for_request || ends_from_sbinit()) return;
    response_due_for_request = 1;
    decided_at = $realtime;
    requests_pending++;
  endfunction

  // Last response of SBINIT may still be in the design's pipeline when that
  // state ends. This excuse doesn't apply to a design that stays in SBINIT for
  // longer
  local function bit ends_from_sbinit();
    return last_state === SBINIT_CODE &&
           $realtime - sbinit_end < SBINIT_WAY_OUT;
  endfunction

  // Design is in a TRAINERROR that it entered from SBINIT
  function bit leaves_from_sbinit();
    return control_vif.link_state === TRAINERROR_CODE && last_state === SBINIT_CODE;
  endfunction

  // Request that isn't sent by the next training was lost
  local function void judge_request();
    if (response_due_for_request)
      `uvm_error("state_ends_by_handshake", $sformatf(
          "expected {TRAINERROR Entry req} after the end at %0t, actual none",
          decided_at))
    response_due_for_request = 0;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if ($realtime - decided_at > SLACK) judge_request();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("sbinit_exit_cause", $sformatf(
        "at most %0t from its last message to the next state",
        longest_way_out), UVM_LOW)
    `uvm_info("done_resps", $sformatf(
        "%0d checked, the longest took %0t", done_answers_judged,
        longest_done_answer), UVM_LOW)
    `uvm_info("training_ends_summary", $sformatf(
        {"%0d requests due, %0d timeouts, %0d responses and %0d releases ",
         "checked, %0d waits not checked for TXSELFCAL"},
        requests_pending, timeouts_judged, answers_judged, releases_judged,
        waits_not_judged), UVM_LOW)
  endfunction

  local function bit takes_link_down(layer_event t);
    logic [3:0] now = t.now.pl_state_sts;
    logic [3:0] past = t.past.pl_state_sts;
    return t.kind == LayerEventStatusChanged &&
           (now == StatusLinkError ||
            is_link_down(now) && !is_link_down(past));
  endfunction

  // Design is in TRAINERROR, by its own decision if its request got no
  // response. A request of the remote causes the transition immediately
  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) begin
      response_due_for_request = 0;
      done_response_pending = 0;
      waits_with_lanes = 0;
      is_asking = 0;
      has_received_end = 0;
      is_training = 0;
      end_request_times.delete();
      carries_packets = 0;
      return;
    end
    if (takes_link_down(t)) delay_request();
    if (t.kind == LayerEventStatusChanged && t.now.pl_state_sts == StatusLinkError)
      note_failure();
    if (t.kind != LayerEventErrorReported || !t.now.pl_trainerror ||
        t.past.pl_trainerror) return;
    delay_request();
    if (is_asking && end_request_times.size() == 0)
      judge_wait("end_req_without_resp", request_time, handshake_limit);
    else if (is_in_sbinit && starving != null) judge_timeout(sbinit_start);
    is_asking = 0;
    is_training = 0;
    is_in_sbinit = 0;
  endfunction
endclass
