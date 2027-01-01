// Remote responds to a recalibration of the design late, only with Stalls,
// or never. Without a response to the first or the last request the link goes
// down. A TX adjust request has no such consequence, and the design only
// finishes the flow
class recalibration_timeout_test extends every_rate_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned LATE_LEAST = 88;
  localparam int unsigned LATE_MOST = 97;

  localparam real LATEST_SHARE = 1.5;

  localparam int unsigned STALLS = 3;

  // Number of time limits that covers all Stalls and the final response
  localparam int unsigned LONGEST_CASE = 6;

  typedef enum int {RecalibrationRespLate, RecalibrationRespOnlyStall,
      RecalibrationRespNever} recalibration_resp_e;

  typedef struct {
    sideband_msg_e request;
    recalibration_resp_e answer;
  } case_s;

  localparam case_s CASES[7] = '{
      '{SidebandMsgRecalTrackPatternInitReq, RecalibrationRespLate},
      '{SidebandMsgRecalTrackPatternInitReq, RecalibrationRespNever},
      '{SidebandMsgRecalTrackTxAdjustReq, RecalibrationRespLate},
      '{SidebandMsgRecalTrackTxAdjustReq, RecalibrationRespOnlyStall},
      '{SidebandMsgRecalTrackTxAdjustReq, RecalibrationRespNever},
      '{SidebandMsgRecalTrackPatternDoneReq, RecalibrationRespLate},
      '{SidebandMsgRecalTrackPatternDoneReq, RecalibrationRespNever}};

  local remote_recalibration remote;

  // Reports that software reads as "any implementation specific internal
  // error", because neither a state nor an RDI handshake timed out
  local realtime logged_at;
  local int unsigned fatal_errors;

  `uvm_component_utils(recalibration_timeout_test)

  covergroup late_flows with function sample(case_s now);
    option.per_instance = 1;
    option.comment = "RECAL-05, late and missing responses to the design's requests";
    request: coverpoint now.request {
      bins of_flow[] = {SidebandMsgRecalTrackPatternInitReq, SidebandMsgRecalTrackTxAdjustReq,
                        SidebandMsgRecalTrackPatternDoneReq};
    }
    answer: coverpoint now.answer;
    both: cross request, answer {
      // Only the response to a TX adjust request can be a Stall
      ignore_bins no_stall = binsof(answer) intersect {RecalibrationRespOnlyStall} &&
          !binsof(request) intersect {SidebandMsgRecalTrackTxAdjustReq};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    late_flows = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.adjusts_at_runtime = 1;
    cfg.remote.adjusts_at_runtime = 1;
    cfg.remote.extra_residency_percent = remote_choices::EXTRA_RESIDENCY_MOST;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    int unsigned order[$size(CASES)];
    stalled_adjustment_catcher catcher =
        stalled_adjustment_catcher::type_id::create("catcher");
    remote = env.remote.recalibration;
    catcher.recalibration = remote;
    uvm_report_cb::add(null, catcher);
    foreach (order[i]) order[i] = i;
    order.shuffle();
    control_vif.recal_enable = 1;
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    fork
      watch_log();
    join_none
    foreach (order[i]) begin
      run_case(CASES[order[i]]);
      bring_up_link();
      exchange_data();
    end
  endtask

  local task watch_log();
    bit had_error;
    forever begin
      @(control_vif.cb);
      if (control_vif.cb.has_fatal_error === 1 && !had_error) begin
        fatal_errors++;
        if (control_vif.cb.failed_by_timeout === 0) logged_at = $realtime;
      end
      if (control_vif.cb.has_fatal_packet === 1) logged_at = $realtime;
      had_error = control_vif.cb.has_fatal_error === 1;
    end
  endtask

  // Wait for an adjustment may time out without an error
  local function void judge_log(case_s now, bit ends_link,
                                int unsigned errors_before);
    realtime limit_at = env.recalibrations.request_time[now.request] +
                        env.remote.residency_limit;
    if (ends_link && logged_at < limit_at)
      `uvm_error("recalibration_end_logged", $sformatf(
          "expected an internal error after %0t for %s %s, actual last at %0t",
          limit_at, now.request.name(), now.answer.name(), logged_at))
    if (!ends_link && fatal_errors != errors_before)
      `uvm_error("recalibration_end_logged", $sformatf(
          "expected no fatal error for %s %s, actual %0d", now.request.name(),
          now.answer.name(), fatal_errors - errors_before))
  endfunction

  local task run_case(case_s now);
    int unsigned errors_before = fatal_errors;
    int unsigned ended_before = env.training_ends.links_ended;
    int unsigned failed_before = env.training_ends.trainings_failed;
    bit is_unanswered = now.answer == RecalibrationRespNever;
    bit ends_link = is_unanswered && now.request != SidebandMsgRecalTrackTxAdjustReq;
    bit is_through;
    `uvm_info("late_handshake", $sformatf("%s %s", now.request.name(),
                                     now.answer.name()), UVM_LOW)
    late_flows.sample(now);
    remote.slow_request = now.request;
    remote.leaves_unanswered = is_unanswered;
    remote.slow_stalls = now.answer == RecalibrationRespOnlyStall ? STALLS : 0;
    remote.slow_answer = $urandom_range(LATE_MOST, LATE_LEAST) *
                         env.remote.residency_limit / PERCENT;
    fork
      begin
        fork
          begin
            fork
              calibrate_local(now.request);
              if (is_unanswered) judge_wait(now.request, failed_before);
            join
            is_through = 1;
          end
          #(LONGEST_CASE * env.remote.residency_limit);
        join_any
        disable fork;
      end
    join
    if (!is_through)
      `uvm_error("recalibration_ends", $sformatf(
          "expected the end of a flow with %s %s, actual none",
          now.request.name(), now.answer.name()))
    remote.slow_request = SidebandMsgUndefined;
    judge_link(now, ends_link,
               env.training_ends.links_ended > ended_before ||
               env.training_ends.trainings_failed > failed_before);
    judge_log(now, ends_link, errors_before);

    // Software has to be able to distinguish this end of the flow from the
    // others
    if (now.request == SidebandMsgRecalTrackTxAdjustReq &&
        control_vif.cb.recal_timed_out !== is_unanswered)
      `uvm_error("recalibration_status", $sformatf(
          "expected software to read a timeout of %0d, actual %0d",
          is_unanswered, control_vif.cb.recal_timed_out))
  endtask

  // Follows the registers, as software does
  local task calibrate_local(sideband_msg_e slow_request);
    @(control_vif.cb);
    control_vif.cb.recal_start <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_start <= 0;
    do @(control_vif.cb);
    while (control_vif.cb.recal_is_tracking !== 1 &&
           env.remote.status.state == StateActive);
    if (env.remote.status.state != StateActive) return;
    if (slow_request == SidebandMsgRecalTrackTxAdjustReq) begin
      control_vif.cb.recal_adjustment <= ADJUSTMENT_BITS'($urandom());
      control_vif.cb.recal_adjust <= 1;
    end else control_vif.cb.recal_finish <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_adjust <= 0;
    control_vif.cb.recal_finish <= 0;
    do @(control_vif.cb);
    while (control_vif.cb.recal_busy !== 0 && env.remote.status.state == StateActive);
  endtask

  // From the last bit of the request to LinkError, or to the request that
  // finishes the flow
  local task judge_wait(sideband_msg_e request, int unsigned failed_before);
    int unsigned received_before = remote.slow_requests_received;
    int unsigned ends_before = remote.end_requests_received;
    realtime limit = env.remote.residency_limit;
    realtime waited;
    wait (remote.slow_requests_received > received_before);
    if (request == SidebandMsgRecalTrackTxAdjustReq) begin
      wait (remote.end_requests_received > ends_before);
      waited = env.recalibrations.end_request_began;
    end else begin
      wait (env.training_ends.trainings_failed > failed_before);
      waited = $realtime;
    end
    waited -= env.recalibrations.request_time[request];
    if (waited < limit || waited > limit * LATEST_SHARE)
      `uvm_error("recalibration_timeout", $sformatf(
          "expected %0t to %0t after %s, actual %0t", limit,
          limit * LATEST_SHARE, request.name(), waited))
  endtask

  local function void judge_link(case_s now, bit ends_link, bit has_ended);
    if (has_ended != ends_link)
      `uvm_error("recalibration_outcome", $sformatf(
          "expected the link %s after %s %s, actual %s",
          ends_link ? "down" : "up", now.request.name(), now.answer.name(),
          has_ended ? "down" : "up"))
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    env.recalibrations.expect_a_finished_flow();
  endfunction
endclass
