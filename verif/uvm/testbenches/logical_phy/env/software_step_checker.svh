// Requirements for the end of a training step by software. An abort ends the
// step in the same way as a finish, once a running test is complete, and the
// design starts no further test in that step. No step ends without a command of
// software
class software_step_checker extends uvm_subscriber #(sideband_packet);
  typedef enum int {AbortCaseNoJob, AbortCaseJobNotStarted, AbortCaseTestRunning} abort_case_e;

  // Spec gives no time, and this value is short compared with the 8 ms of a
  // state
  localparam realtime LONGEST_END = 5us;

  // Start that was requested before the abort may still be sent, after the
  // packet on the wire and one that was queued. A packet takes 64 UI and has at
  // least 32 UI of low after it, and data is sent as a separate packet
  localparam realtime SIDEBAND_UI = 1.25ns;
  localparam realtime PACKET_GAP = 32 * SIDEBAND_UI;
  localparam realtime PACKET_TIME = 64 * SIDEBAND_UI + PACKET_GAP;
  localparam int unsigned QUEUED_MOST = 1;

  // Maximum low time of the design between two packets that were both queued
  localparam realtime QUEUE_GAP = PACKET_GAP + 4 * SIDEBAND_UI;

  // Tolerance between the time that software set for the step and the design's
  // clock
  localparam realtime WATERMARK_SLACK = 20ns;

  software_tuner software;

  // Steps that ended at the time that software set
  int unsigned watermarks_met;

  // Jobs that were active when software aborted. Their results are dropped
  int unsigned results_dropped;
  int unsigned aborts;

  local virtual control_if control_vif;
  local training_state_e step = StateReset;
  local bit is_in_step;
  local bit is_ended_by_software;

  // Design's end request of the step is sent. Commands of software until
  // the start of the next step have no effect
  local bit is_step_finished;

  // Same until the design sends a different request. The step ends once,
  // regardless of the side that ends it, also when the remote ends the training
  local bit has_sent_end_request;
  local bit is_aborted;
  local realtime aborted_at;
  local abort_case_e moment;
  local realtime longest_end;
  local realtime latest_request;

  // Whether the engine of the design's own test was running when software
  // aborted
  local bit was_tx_test_running;
  local bit was_rx_test_running;
  local realtime last_packet_end;

  local bit has_test;

  // Job that the design accepted and for which it hasn't started a test. The
  // acceptance is used in place of the request, because the internal request
  // isn't visible at the pins
  local bit has_open_job;
  local realtime taken_at;

  // Maximum time of the step before the watermark ends it. The start times are
  // stored, because more than one step may start while a message is on the wire
  local realtime step_began;
  local realtime step_starts[$];
  local realtime held_until;
  local sideband_msg_e open_request = SidebandMsgUndefined;

  // Packets of the design between the abort and the start of a test
  local int unsigned packets_queued_before;
  local realtime time_queued_before;

  `uvm_component_utils(software_step_checker)

  covergroup abort_places with function sample(abort_case_e moment,
                                               training_state_e state);
    option.per_instance = 1;
    option.comment = "TRAIN-12, a step that software aborts";
    moments: coverpoint moment;
    steps: coverpoint state {
      bins steps[] = {StateMbTrainValVref, StateMbTrainDataVref,
                      StateMbTrainValTrainCenter, StateMbTrainValTrainVref,
                      StateMbTrainDataTrainCenter1, StateMbTrainDataTrainVref,
                      StateMbTrainRxDeskew, StateMbTrainDataTrainCenter2};
    }
    both: cross moments, steps;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    abort_places = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  // 1 if the design is between its first and its last request of a step
  function bit is_in(training_state_e state);
    return is_in_step && step == state;
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      logic [4:0] seen_step = control_vif.cb.training_step;
      @(control_vif.cb);
      if (control_vif.cb.training_step !== seen_step) begin
        is_step_finished = 0;
        step_began = $realtime;
        step_starts.push_back(step_began);
      end
      if (!software.is_running) continue;
      if (software.uses_watermark && is_in_step && is_tuned(step))
        judge_watermark_end();
      if (control_vif.cb.software_job_taken === 1) begin
        has_open_job = 1;
        taken_at = $realtime;
      end
      if (control_vif.cb.software_finish === 1 && !is_step_finished)
        is_ended_by_software = 1;
      if (control_vif.cb.software_abort === 1) note_abort();
    end
  endtask

  // If the watermark is equal to the limit or longer, a step ends as early as
  // possible
  local function realtime time_to_watermark();
    if (control_vif.cb.software_watermark >= control_vif.cb.state_timeout) return 0;
    return (control_vif.cb.state_timeout - control_vif.cb.software_watermark) *
           logical_phy_config::CLOCK_PERIOD;
  endfunction

  // Running test completes first, and the remote may use its full response
  // time
  local function void judge_watermark_end();
    if (has_test || open_request != SidebandMsgUndefined ||
        control_vif.cb.software_phase_requested === 1 || control_vif.cb.is_paused === 1 ||
        $realtime < step_began + time_to_watermark()) held_until = $realtime;
    if ($realtime - held_until <= LONGEST_END) return;
    `uvm_error("watermark_ends_step", $sformatf(
        "expected the design's end request of %s %0t after its start, actual none",
        step.name(), time_to_watermark()))
    held_until = $realtime;
  endfunction

  // Step may have ended before the last bit of its end request is sent, so
  // the first bit determines the step
  local function void judge_watermark(sideband_packet t);
    realtime began;
    while (step_starts.size() > 1 && step_starts[1] <= t.start_time)
      void'(step_starts.pop_front());
    if (step_starts.size() > 0) began = step_starts[0];
    if (!software.uses_watermark || is_ended_by_software) return;
    judging_log::note(get_name());
    watermarks_met++;
    if (t.start_time - began < time_to_watermark() - WATERMARK_SLACK)
      `uvm_error("watermark_unchanged", $sformatf(
          "expected no %s before %0t in the step, actual after %0t",
          t.message.name(), time_to_watermark(), t.start_time - began))
  endfunction

  local function void note_open(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    if (t.message == SidebandMsgTrainErrorEntryReq || t.message == SidebandMsgSbInitOutOfReset)
      open_request = SidebandMsgUndefined;
    else if (t.direction == SidebandDirectionToRemote) begin
      if (messages.is_training_request(t.message)) open_request = t.message;
    end else if (open_request != SidebandMsgUndefined &&
                 t.message == messages.response_to(open_request))
      open_request = SidebandMsgUndefined;
  endfunction

  local function void note_abort();
    moment = AbortCaseNoJob;
    if (is_aborted || is_in_step && !is_tuned(step)) return;
    if (control_vif.cb.software_job_busy) results_dropped++;
    if (has_test) moment = AbortCaseTestRunning;
    else if (control_vif.cb.software_job_valid || control_vif.cb.software_job_busy)
      moment = AbortCaseJobNotStarted;
    aborts++;
    if (is_in_step) note_place();
    is_ended_by_software = 1;
    is_aborted = 1;
    was_tx_test_running = control_vif.cb.software_holds_tx === 1;
    was_rx_test_running = control_vif.cb.software_holds_rx === 1;
    aborted_at = $realtime;
    packets_queued_before = 0;
    time_queued_before = 0;
    fork
      judge_end();
    join_none
  endfunction

  local function void note_place();
    abort_places.sample(moment, step);
    `uvm_info("abort_summary", $sformatf("%s in %s", moment.name(), step.name()),
              UVM_LOW)
  endfunction

  // Time stops while a test has to complete first
  local task judge_end();
    realtime free_since = $realtime;
    while (is_aborted) begin
      if (has_test || control_vif.cb.software_phase_requested === 1 ||
          control_vif.cb.software_sweep_waits === 1) free_since = $realtime;
      if ($realtime - free_since > LONGEST_END) begin
        `uvm_error("abort_ends_step", $sformatf(
            "expected the design's end request of %s after the abort at %0t, %s",
            step.name(), aborted_at, "actual none"))
        return;
      end
      @(control_vif.cb);
    end
    if ($realtime - free_since > longest_end)
      longest_end = $realtime - free_since;
  endtask

  virtual function void write(sideband_packet t);
    training_state_e found;
    note_open(t);
    if (t.message inside {SidebandMsgTrainErrorEntryReq, SidebandMsgTrainErrorEntryResp,
                          SidebandMsgSbInitOutOfReset}) begin
      // Design's end request may already be on the wire when the remote
      // ends the training. The command of software that caused the request
      // counts until the request is sent, or until the design leaves the step
      // with its response
      bit is_test_retained = is_ended_by_software && t.direction == SidebandDirectionFromRemote &&
                    t.message == SidebandMsgTrainErrorEntryReq;
      leave_step();
      if (t.message == SidebandMsgSbInitOutOfReset) has_sent_end_request = 0;
      is_ended_by_software = is_test_retained;
      has_test = 0;
    end else if (t.direction == SidebandDirectionFromRemote) note_answer(t.message);
    else if (is_test_start(t.message)) start_test(t);
    else begin
      if (is_aborted) note_queued_before(t);
      if (training_order_checker::find_state(t.message, found))
        follow(t, found);
    end
  endfunction

  local function void follow(sideband_packet t, training_state_e found);
    sideband_msg_e message = t.message;
    if (is_last_request(message)) begin
      if (software.is_running && is_tuned(found) && has_sent_end_request)
        `uvm_error("software_ends_step", $sformatf(
            "expected one %s, actual another", message.name()))
      else if (software.is_running && !software.uses_watermark &&
               is_tuned(found) && !is_ended_by_software)
        `uvm_error("software_ends_step", $sformatf(
            "expected no %s before software ends the step, actual one",
            message.name()))
      else if (software.is_running && is_tuned(found)) judge_watermark(t);
      leave_step();
      is_step_finished = 1;
      has_sent_end_request = 1;
      return;
    end
    has_sent_end_request = 0;
    if (!is_in(found)) begin
      // Software observes the step before the design's request is on the wire,
      // so its command may already have been given
      if (is_in_step) leave_step();
      step = found;
      is_in_step = 1;
      if (is_aborted) note_place();
    end
  endfunction

  local function void leave_step();
    is_in_step = 0;
    is_ended_by_software = 0;
    is_aborted = 0;
    has_open_job = 0;
  endfunction

  local function void note_queued_before(sideband_packet t);
    if (t.start_time > aborted_at) packets_queued_before++;
    last_packet_end = $realtime;
    time_queued_before += t.opcode == SidebandOpcodeMessageWithData ? 2 * PACKET_TIME : PACKET_TIME;
  endfunction

  local function void start_test(sideband_packet t);
    bit was_requested_before_abort = has_open_job && taken_at <= aborted_at;
    realtime allowed = time_queued_before > PACKET_GAP ? time_queued_before : PACKET_GAP;

    // Start of a test that was already running may be queued after one
    // response to the remote, and that response may start later than a packet
    // time after the abort
    bit is_behind_answer = packets_queued_before == QUEUED_MOST && was_test_running(t) &&
                           t.start_time <= last_packet_end + QUEUE_GAP;
    has_test = 1;
    has_open_job = 0;
    if (!is_aborted || t.start_time <= aborted_at) return;
    if (!was_requested_before_abort || packets_queued_before > QUEUED_MOST ||
        t.start_time > aborted_at + allowed && !is_behind_answer)
      `uvm_error("no_test_after_abort", $sformatf(
          {"expected no test in %s after the abort at %0t, actual one from ",
           "%0t on, last job taken at %0t, %0d packets queued before it"},
          step.name(), aborted_at, t.start_time, taken_at, packets_queued_before))
    else if ($realtime - aborted_at > latest_request)
      latest_request = $realtime - aborted_at;
  endfunction

  local function bit was_test_running(sideband_packet t);
    return t.message inside {SidebandMsgStartTxInitDToCPointTestReq,
                             SidebandMsgStartTxInitDToCEyeSweepReq} ?
        was_tx_test_running : was_rx_test_running;
  endfunction

  local function void note_answer(sideband_msg_e message);
    case (message)
      SidebandMsgEndTxInitDToCPointTestResp, SidebandMsgEndTxInitDToCEyeSweepResp,
      SidebandMsgEndRxInitDToCPointTestResp, SidebandMsgEndRxInitDToCEyeSweepResp:
        has_test = 0;
      default: ;
    endcase
  endfunction

  local function bit is_test_start(sideband_msg_e message);
    return message inside {
        SidebandMsgStartTxInitDToCPointTestReq, SidebandMsgStartTxInitDToCEyeSweepReq,
        SidebandMsgStartRxInitDToCPointTestReq,
        SidebandMsgStartRxInitDToCEyeSweepReq};
  endfunction

  local function bit is_tuned(training_state_e state);
    return state inside {
        StateMbTrainValVref, StateMbTrainDataVref, StateMbTrainValTrainCenter,
        StateMbTrainValTrainVref, StateMbTrainDataTrainCenter1, StateMbTrainDataTrainVref,
        StateMbTrainRxDeskew, StateMbTrainDataTrainCenter2};
  endfunction

  local function bit is_last_request(sideband_msg_e message);
    return message inside {
        SidebandMsgMbInitRepairMbEndReq, SidebandMsgMbTrainValVrefEndReq,
        SidebandMsgMbTrainDataVrefEndReq, SidebandMsgMbTrainRxClkCalDoneReq,
        SidebandMsgMbTrainValTrainCenterDoneReq,
        SidebandMsgMbTrainValTrainVrefDoneReq, SidebandMsgMbTrainDataTrainCenter1EndReq,
        SidebandMsgMbTrainDataTrainVrefEndReq, SidebandMsgMbTrainRxDeskewEndReq,
        SidebandMsgMbTrainDataTrainCenter2EndReq, SidebandMsgMbTrainLinkSpeedDoneReq};
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (watermarks_met > 0)
      `uvm_info("watermarks", $sformatf("%0d steps ended at the watermark",
                                        watermarks_met), UVM_LOW)
    if (aborts == 0) return;
    `uvm_info("software_aborts", $sformatf(
        "%0d, step ended at most %0.1f ns later, request after it %0.1f ns",
        aborts, longest_end / 1ns, latest_request / 1ns), UVM_LOW)
  endfunction
endclass
