`uvm_analysis_imp_decl(_on_wire)

// Number of trainings of the design per trigger. "Hardware is permitted to
// attempt training multiple times", and a register defines the number of
// retries. Until the retries are used up a failed training restarts
// automatically and RDI doesn't report it. After that "Physical Layer must
// escalate a fatal error" if software or the local Adapter requested the
// training. The spec requires no escalation if only the remote did
class training_retry_checker extends uvm_subscriber #(layer_event);
  typedef enum int {TrainingInitiatorNone, TrainingInitiatorLocal,
      TrainingInitiatorRemote} training_initiator_e;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] LINKINIT_CODE = 4;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // Spec defines no time limit for either one. RDI reports the failure
  // while the design is still in TRAINERROR or directly after it, and a new
  // training starts as soon as RESET may end
  localparam realtime LONGEST_ESCALATION = 1us;
  localparam realtime LONGEST_START = 1us;

  // Starts when the remote selects its response, and includes that message and
  // the two that end the training
  localparam realtime LONGEST_REFUSAL = 3us;

  // State pin changes one or two clocks after the state
  localparam realtime SLACK = 5ns;

  realtime residency_minimum;

  // Only for tests whose trainings fail for reasons that never take RDI down
  // regardless of the count. Wrong parity and lp_linkerror of the local Adapter
  // do take RDI down
  bit judges_silence;

  int unsigned attempts;
  int unsigned retries;
  int unsigned escalations;

  training_trigger_checker triggers;
  local bit may_retry;
  local int unsigned retries_allowed;

  failure_reason_checker failure_reasons;
  adapter_edge_watch adapter_edges;
  int unsigned unreported_escalations;
  int unsigned silent_with_request;

  // State when RDI entered LinkError. It records whether the link was already
  // down, and whether a handshake edge without a response from the Adapter was
  // reported at that time
  local bit was_link_down;
  local bit is_for_late_edge;

  // Remote's response in MBINIT.PARAM
  remote_link_status status;

  // Two dies can miss each other in every round, and then no link comes up.
  // No test lets this many trainings fail intentionally
  localparam int unsigned FAILURES_IN_ROW_MOST = 100;
  int unsigned failures_in_row;
  event has_failed;

  // Number of times that RDI had to enter LinkError
  int unsigned escalations_due;
  int unsigned silent_failures;
  int unsigned mismatch_failures;
  int unsigned local_errors;

  // In LINKINIT the time limit of the state and that of the design's request
  // for Active expire at nearly the same time, because "Physical Layer sideband
  // handshakes for RDI state transitions with remote Link partner also timeout
  // after 8 ms". So RDI may enter LinkError there with a retry left. That isn't
  // an escalation, so pl_trainerror stays low
  uvm_analysis_imp_on_wire #(sideband_packet,
                             training_retry_checker) wire_imp;
  local realtime linkinit_since;
  local realtime active_request_time;
  local bit is_active_answered;
  local bit has_remote_requested;
  int unsigned requests_run_out;

  local virtual control_if control_vif;
  local virtual rdi_if rdi_vif;

  local training_initiator_e owner;
  local int unsigned failed;
  bit is_to_retry;
  local bit is_down;
  local logic [3:0] last_state;
  local realtime reset_start;
  local realtime longest_start;
  local realtime longest_escalation;

  `uvm_component_utils(training_retry_checker)

  covergroup failures with function sample(int unsigned amount,
                                           int unsigned count, training_initiator_e owner);
    option.per_instance = 1;
    option.comment = "trainings that fail in a row and the retries left";
    allowed: coverpoint amount {bins amounts[] = {[0:3]};}
    in_a_row: coverpoint count {bins counts[] = {[1:4]};}
    asked_by: coverpoint owner {bins sides[] = {TrainingInitiatorLocal, TrainingInitiatorRemote};}
    reached: cross allowed, in_a_row, asked_by {
      // Count restarts after the last allowed failure
      ignore_bins over = reached with (in_a_row > allowed + 1);
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    failures = new();
    wire_imp = new("wire_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(
            this, "", "control", control_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "an interface of the testbench is missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(posedge control_vif.starts_training);
        note_trigger();
      end
      forever begin
        @(control_vif.link_state);
        if (control_vif.reset === 0) follow_state();
        last_state = control_vif.link_state;
      end
      forever begin
        @(posedge rdi_vif.lp_linkerror);
        if (control_vif.reset === 0 &&
            control_vif.link_state inside {[SBINIT_CODE:LINKINIT_CODE]})
          judge_local_error();
      end
      forever begin
        wait (status.has_parameter_mismatch);
        judge_parameter_mismatch();
        wait (!status.has_parameter_mismatch);
      end
      forever begin
        @(posedge control_vif.reset);
        forget();
        is_down = 0;
      end
    join
  endtask

  local function void forget();
    owner = TrainingInitiatorNone;
    failed = 0;
    is_to_retry = 0;
    may_retry = 0;
  endfunction

  // Software or the local Adapter requested a training. RDI shows Reset during
  // the whole training, so in a training that the remote started this is also a
  // trigger, and the design becomes the initiator
  local function void note_trigger();
    owner = TrainingInitiatorLocal;
  endfunction

  virtual function void write(layer_event t);
    if (t.kind == LayerEventStatusChanged) begin
      if (t.now.pl_state_sts == StatusLinkError) begin
        is_for_late_edge =
            adapter_edges.has_ended_link(adapter_edge_watch::HandshakeEdgeClock) ||
            adapter_edges.has_ended_link(adapter_edge_watch::HandshakeEdgeStall);
        was_link_down = t.past.pl_state_sts == StatusReset;
      end
      is_down = is_link_down(t.now.pl_state_sts) &&
                t.now.pl_state_sts != StatusReset;
      if (is_down) forget();
    end
    if (t.kind == LayerEventRequestChanged && t.now.pl_state_sts == StatusReset &&
        t.past.lp_state_req == RequestNop &&
        t.now.lp_state_req == RequestActive) note_trigger();
  endfunction

  local function void follow_state();
    case (control_vif.link_state)
      RESET_CODE: begin
        reset_start = $realtime;
        if (is_to_retry) fork
          await_start();
        join_none
      end
      SBINIT_CODE: start_attempt();
      LINKINIT_CODE: linkinit_since = $realtime;
      ACTIVE_CODE: begin
        failures_in_row = 0;
        forget();
      end

      // Local Adapter may end a training. In this case no retry is used,
      // because the Adapter requested the end itself
      TRAINERROR_CODE: begin
        if (last_state != ACTIVE_CODE) count_in_row();
        if (rdi_vif.lp_linkerror === 1) forget();
        else if (last_state inside {[SBINIT_CODE:LINKINIT_CODE]} &&
                     !is_down)
          note_failure();
      end
      default: ;
    endcase
  endfunction

  local function void count_in_row();
    failures_in_row++;
    -> has_failed;
    if (failures_in_row > FAILURES_IN_ROW_MOST)
      `uvm_fatal("link_never_up", $sformatf(
          "%0d trainings in a row have failed", failures_in_row))
  endfunction

  local function void start_attempt();
    attempts++;
    active_request_time = -1;
    is_active_answered = 0;
    has_remote_requested = 0;
    triggers.judge_start(may_retry);

    // Number applies from the trigger
    if (!may_retry) retries_allowed = control_vif.retry_amount;
    may_retry = 0;
    if (owner == TrainingInitiatorNone) owner = TrainingInitiatorRemote;
    if (!is_to_retry) return;
    is_to_retry = 0;
    judging_log::note(get_name());
    retries++;
    if ($realtime - reset_start < residency_minimum - SLACK)
      `uvm_error("retry_after_reset", $sformatf(
          "expected at least %0t in RESET before a retry, actual %0t",
          residency_minimum, $realtime - reset_start))
    if ($realtime - reset_start - residency_minimum > longest_start)
      longest_start = $realtime - reset_start - residency_minimum;
  endfunction

  // Stall restarts the complete time limit of the design's request
  virtual function void write_on_wire(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionToRemote) begin
      if (t.message == SidebandMsgLinkMgmtRdiReqActive) active_request_time = $realtime;
      return;
    end
    if (t.message == SidebandMsgLinkMgmtRdiReqActive) has_remote_requested = 1;
    if (t.message != SidebandMsgLinkMgmtRdiRspActive) return;
    if (t.is_stall()) active_request_time = $realtime;
    else if (t.message_info == 0) is_active_answered = 1;
  endfunction

  local function bit has_run_out_in_linkinit();
    return last_state == LINKINIT_CODE && control_vif.state_timeout != 0 &&
           $realtime - linkinit_since >=
               control_vif.state_timeout * logical_phy_config::CLOCK_PERIOD;
  endfunction

  local function bit has_request_run_out();
    return rdi_vif.pl_state_sts === StatusLinkError && rdi_vif.pl_trainerror !== 1 &&
           active_request_time >= linkinit_since &&
           !(is_active_answered && has_remote_requested) &&
           control_vif.handshake_timeout != 0 &&
           $realtime - active_request_time >=
               control_vif.handshake_timeout * logical_phy_config::CLOCK_PERIOD;
  endfunction

  local function void note_failure();
    bit may_run_out = has_run_out_in_linkinit();
    failed++;
    failures.sample(retries_allowed, failed, owner);
    `uvm_info("training_failed", $sformatf(
        "number %0d with %0d retries, requested by %s", failed,
        retries_allowed, owner.name()), UVM_LOW)
    may_retry = failed <= retries_allowed;
    if (may_retry) begin
      is_to_retry = 1;
      if (judges_silence) fork
        judge_silence(may_run_out);
      join_none
    end else begin
      if (owner == TrainingInitiatorLocal) begin
        escalations_due++;
        fork
          judge_escalation();
        join_none
      end
      else if (owner == TrainingInitiatorRemote && judges_silence) fork
        judge_silence(may_run_out);
      join_none
      failed = 0;
      owner = TrainingInitiatorNone;
    end
  endfunction

  // With incompatible parameters no retry can succeed, so this failure is fatal
  // immediately and regardless of the initiator. RDI may report it before the
  // two dies have ended the training together
  local task judge_parameter_mismatch();
    bit is_failure_reported, is_over;
    mismatch_failures++;
    escalations_due++;
    fork
      begin
        fork
          begin
            wait (rdi_vif.pl_state_sts === StatusLinkError &&
                  rdi_vif.pl_trainerror === 1);
            is_failure_reported = 1;
            wait (control_vif.link_state === TRAINERROR_CODE);
            is_over = 1;
          end
          @(posedge control_vif.reset);
          #(LONGEST_REFUSAL);
        join_any
        disable fork;
      end
    join
    if (control_vif.reset === 0 && !is_over)
      `uvm_error("parameter_mismatch_is_fatal", $sformatf(
          "expected LinkError, pl_trainerror and TRAINERROR, actual %s",
          is_failure_reported ? "no TRAINERROR" : "no report on RDI"))
  endtask

  // Local Adapter needs no pl_trainerror for its own error, but RDI enters
  // LinkError
  local task judge_local_error();
    realtime start = $realtime;
    local_errors++;
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError);
          @(posedge control_vif.reset);
          #(LONGEST_ESCALATION);
        join_any
        disable fork;
      end
    join
    if (control_vif.reset === 0 && rdi_vif.pl_state_sts !== StatusLinkError)
      `uvm_error("local_error_on_rdi", $sformatf(
          "expected LinkError after lp_linkerror in a training at %0t, %s",
          start, "actual none"))
  endtask

  // `pl_trainerror` isn't due for a fault of the local Adapter while the link
  // is down. "Implementations are permitted to map any fatal error" to it. If
  // the Adapter also requested an exit, only a missing handshake edge that
  // caused the LinkError counts
  local function bit is_for_late_adapter(realtime start);
    if (!(failure_reasons.judged_at inside {[start - SLACK : start + SLACK]}) ||
        !was_link_down) return 0;
    return failure_reasons.is_adapter_alone ||
           failure_reasons.has_adapter_request_as_well &&
               is_for_late_edge;
  endfunction

  local task judge_escalation();
    realtime start = $realtime;
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError &&
                rdi_vif.pl_trainerror === 1);
          @(posedge control_vif.reset);
          #(LONGEST_ESCALATION);
        join_any
        disable fork;
      end
    join
    if (control_vif.reset !== 0) return;
    if (rdi_vif.pl_state_sts === StatusLinkError && rdi_vif.pl_trainerror !== 1 &&
        is_for_late_adapter(start)) begin
      unreported_escalations++;
      silent_with_request += failure_reasons.has_adapter_request_as_well;
      `uvm_info("escalation_without_report", $sformatf(
          "the failure at %0t is the local Adapter's%s", start,
          failure_reasons.has_adapter_request_as_well ? ", which also requested an exit" :
                                                  ""), UVM_LOW)
      return;
    end
    if (rdi_vif.pl_state_sts !== StatusLinkError || rdi_vif.pl_trainerror !== 1) begin
      `uvm_error("failure_escalated", $sformatf(
          "expected LinkError and pl_trainerror after the failure at %0t, %s",
          start, "actual none"))
      return;
    end
    escalations++;
    if ($realtime - start > longest_escalation)
      longest_escalation = $realtime - start;
  endtask

  // RDI reports nothing until the next training or until the wait for one ends
  local task judge_silence(bit may_run_out);
    realtime start = $realtime;
    bit is_failure_reported;
    fork
      begin
        fork
          begin
            wait (rdi_vif.pl_state_sts === StatusLinkError ||
                  rdi_vif.pl_trainerror === 1);
            uvm_wait_for_nba_region();
            is_failure_reported = 1;
          end
          @(posedge control_vif.reset);
          wait (control_vif.link_state === SBINIT_CODE);
          #(residency_minimum);
        join_any
        disable fork;
      end
    join
    if (is_failure_reported && may_run_out && has_request_run_out()) begin
      requests_run_out++;
      `uvm_info("req_timed_out", $sformatf(
          "LinkError %0t after the design's request for Active, %0t after the failure",
          $realtime - active_request_time, $realtime - start), UVM_LOW)
      return;
    end
    silent_failures++;
    if (is_failure_reported)
      `uvm_error("failure_not_shown_on_rdi", $sformatf(
          "expected RDI in Reset after the failure at %0t, actual %s", start,
          "an error"))
  endtask

  local task await_start();
    #(residency_minimum + LONGEST_START);
    if (is_to_retry && control_vif.link_state === RESET_CODE) begin
      is_to_retry = 0;
      `uvm_error("retry_starts", $sformatf(
          "expected a new training after RESET at %0t, actual none",
          reset_start))
    end
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("training_retries_summary", $sformatf(
        {"%0d attempts, %0d retries at most %0t after the least time in ",
         "RESET, %0d escalated in at most %0t, %0d kept from RDI, %0d with ",
         "incompatible parameters, %0d ended by lp_linkerror, %0d with the design's ",
         "request for Active run out in LINKINIT, %0d without pl_trainerror ",
         "for the local Adapter, %0d of them with a request for an exit"},
        attempts, retries, longest_start, escalations, longest_escalation,
        silent_failures, mismatch_failures, local_errors, requests_run_out,
        unreported_escalations, silent_with_request), UVM_LOW)
  endfunction
endclass
