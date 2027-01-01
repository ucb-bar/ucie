// Software pauses the training to inspect the link. The design stops until
// software resumes the training, for any duration, and pauses at most once at
// that point. The next message of the remote for this state also ends the
// pause. The spec doesn't define whether a test that the remote starts is such
// a message, so the design may resume or stay paused. The design responds to
// the test in both cases
class pause_checker extends uvm_subscriber #(sideband_packet);
  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] TRAINERROR_CODE = 7;
  localparam logic [2:0] BEFORE_CALIBRATION = 3'b001;
  localparam logic [2:0] IN_FIRST_TRAINING_STEP = 3'b010;

  // Time from the bit that resumes the training to the end of the pause
  localparam realtime LONGEST_START = 2us;

  // Time for a packet that was in the pipeline when the pause started
  localparam realtime WAY_OUT = 400ns;

  // Time for the response to a message of a test, which depends on no other
  // component
  localparam realtime LONGEST_ANSWER = 2us;

  // Count and the pin may each differ from the state change by one clock
  localparam realtime SLACK = 2 * 1.25ns;

  localparam sideband_msg_e TESTS[] = '{
      SidebandMsgStartTxInitDToCPointTestReq, SidebandMsgStartTxInitDToCEyeSweepReq,
      SidebandMsgStartRxInitDToCPointTestReq, SidebandMsgStartRxInitDToCEyeSweepReq,
      SidebandMsgLfsrClearErrorReq, SidebandMsgTxInitDToCResultsReq,
      SidebandMsgRxInitDToCTxCountDoneReq, SidebandMsgRxInitDToCResultsReq,
      SidebandMsgEndTxInitDToCPointTestReq, SidebandMsgEndTxInitDToCEyeSweepReq,
      SidebandMsgEndRxInitDToCPointTestReq, SidebandMsgEndRxInitDToCEyeSweepReq};

  // Software may read the remaining time at any moment. The count and the pin
  // may each differ from the state change by a few cycles
  localparam int unsigned CLOCKS_TO_READ = 100;
  localparam int CLOCKS_OFF = 4;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] ACTIVE_CODE = 5;

  // Request to end the training may wait for a few packets before it, each
  // followed by a low time
  localparam int unsigned PACKETS_BEFORE_END = 8;
  localparam realtime WAY_TO_END = PACKETS_BEFORE_END * (64 + 32) * 1.25ns;
  local bit is_ending;

  realtime residency_limit;

  int unsigned times_read;
  int unsigned pauses_seen;
  int unsigned continuation_seen;
  int unsigned tests_served;
  int unsigned times_judged;

  local virtual control_if control_vif;
  local bit is_paused;
  local bit may_go_on;
  local bit has_paused;
  local realtime paused_at;
  local realtime failure_report_time;
  local realtime entered_at;
  local realtime time_paused;
  local realtime last_waited;

  // Stall restarts the time limit. The time at which the design processes the
  // Stall isn't known exactly
  local bit has_stalled;

  // Tests of the remote, each until its response
  local sideband_msg_e tests_open[$];
  local sideband_msg_e last_request = SidebandMsgUndefined;

  `uvm_component_utils(pause_checker)

  covergroup pauses with function sample(logic [2:0] place, bit by_register);
    option.per_instance = 1;
    option.comment = "PHY Initialization and Debug, pause and resume";
    where_it_stops: coverpoint place {
      bins places[] = {BEFORE_CALIBRATION, IN_FIRST_TRAINING_STEP};
    }
    who_goes_on: coverpoint by_register;
    all: cross where_it_stops, who_goes_on;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    pauses = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  // Step that software selected is the last one that the design started
  local function sideband_msg_e step_to_stop_in();
    case (control_vif.pause_place)
      BEFORE_CALIBRATION:     return SidebandMsgMbInitParamConfigurationReq;
      IN_FIRST_TRAINING_STEP: return SidebandMsgMbTrainValVrefStartReq;
      default:                return SidebandMsgUndefined;
    endcase
  endfunction

  // Remote's test may arrive during the pause or continue into it
  local task await_answer(sideband_msg_e request);
    bit is_over;
    tests_open.push_back(request);
    fork
      begin
        fork
          begin
            wait (!(request inside {tests_open}));
            tests_served++;
          end
          begin
            wait (control_vif.reset === 1 ||
                  control_vif.link_state inside {RESET_CODE, TRAINERROR_CODE});
            is_over = 1;
          end
          #(LONGEST_ANSWER);
        join_any
        disable fork;
      end
    join
    if (request inside {tests_open} && !is_over)
      `uvm_error("test_served_in_pause", $sformatf(
          "expected a response to %s within %0t, actual none", request.name(),
          LONGEST_ANSWER))
    tests_open = tests_open.find with (item != request);
  endtask

  // Reported once per state, so that the run continues until the actual timeout
  local bit is_exit_reported;

  // No state times out before its time limit, and the pause doesn't count
  local task watch_time();
    fork
      forever begin
        @(control_vif.link_state or control_vif.training_step);
        last_waited = time_waited();
        entered_at = $realtime;
        time_paused = 0;
        has_stalled = 0;
        is_exit_reported = 0;
        if (control_vif.link_state === SBINIT_CODE) is_ending = 0;
        if (is_paused) paused_at = $realtime;
      end
      forever begin
        @(posedge control_vif.has_timed_out);
        if (control_vif.reset === 0) judge_time();
      end
      forever begin
        repeat (CLOCKS_TO_READ) @(negedge control_vif.clock);
        if (control_vif.reset === 0) judge_time_left();
      end
    join
  endtask

  // Without a limit nothing is counted, and the register reads all ones
  local function void judge_time_left();
    int left = 32'(control_vif.time_left);
    int limit = 32'(control_vif.state_timeout);
    int waited = int'(time_waited() / logical_phy_config::CLOCK_PERIOD);
    int expected = waited < limit ? limit - waited : 0;
    if (control_vif.link_state inside {RESET_CODE, ACTIVE_CODE, TRAINERROR_CODE} ||
        waited < CLOCKS_OFF) return;
    judging_log::note(get_name());
    times_read++;
    if (limit == 0 ? control_vif.time_left !== '1 :
        $isunknown(control_vif.time_left) || left < expected - CLOCKS_OFF ||
        !has_stalled && left > expected + CLOCKS_OFF)
      fork
        report_time_left(expected, limit, left);
      join_none
  endfunction

  // Once the design ends the training, the remaining time of the state has no
  // meaning. This is visible on the wire only later
  local task report_time_left(int expected, int limit, int left);
    realtime read_at = $realtime;
    #(CLOCKS_OFF * logical_phy_config::CLOCK_PERIOD);
    if (entered_at > read_at) return;
    #(WAY_TO_END);
    if (is_ending || is_exit_reported) return;
    is_exit_reported = 1;
    `uvm_error("time_remaining", $sformatf(
        "expected %0d clocks left of %0d at %0t, actual %0d", expected, limit,
        read_at, left))
  endtask

  local function realtime time_waited();
    realtime waited = $realtime - entered_at - time_paused;
    return is_paused ? waited - ($realtime - paused_at) : waited;
  endfunction

  // Pin may rise with the transition to TRAINERROR, and it belongs to the
  // previous state in that case
  local function void judge_time();
    realtime waited = $realtime == entered_at ? last_waited : time_waited();
    judging_log::note(get_name());
    times_judged++;
    if (waited < residency_limit - SLACK)
      `uvm_error("timeout_after_full_time", $sformatf(
          "expected a timeout after %0t beside the pause, actual after %0t",
          residency_limit, waited))
  endfunction

  virtual function void write(sideband_packet t);
    if (t.message == SidebandMsgTrainErrorEntryReq) is_ending = 1;
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionToRemote) begin
        has_paused = 0;
        may_go_on = 0;
      end
      return;
    end
    if (t.direction == SidebandDirectionFromRemote) begin
      if (t.message_info == MESSAGE_STALL) has_stalled = 1;

      // Only a message of the remote for this state resumes the design
      if (is_paused && t.message != sideband_message_table::get().response_to(
                                        last_request)) go_on(0);
      if (!is_paused) return;
      if (t.message inside {TESTS}) fork
        await_answer(t.message);
      join_none
      else if (sideband_message_table::get().is_training_request(t.message))
      fork
        await_start("remote_ends_pause");
      join_none
      return;
    end
    foreach (tests_open[i])
      if (sideband_message_table::get().answers(t.message, tests_open[i])) begin
        tests_open.delete(i);
        break;
      end
    if (!sideband_message_table::get().is_training_request(t.message)) return;
    if (is_paused && !may_go_on && t.start_time > paused_at + WAY_OUT)
      `uvm_error("pause_held_until_resume", $sformatf(
          "expected no request before the design continues, actual %s",
          t.convert2string()))
    if (control_vif.pause_place != 0 && last_request == step_to_stop_in() &&
        last_request != t.message && !has_paused && !may_go_on)
      `uvm_error("pause_entered", $sformatf(
          "expected a pause after %s, actual %s", last_request.name(),
          t.convert2string()))
    last_request = t.message;
  endfunction

  local function void go_on(bit by_register);
    if (may_go_on) return;
    may_go_on = 1;
    failure_report_time = $realtime;
    judging_log::note(get_name());
    continuation_seen++;
    pauses.sample(control_vif.pause_place, by_register);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(posedge control_vif.is_paused);
        note_pause();
      end
      forever begin
        @(negedge control_vif.is_paused);
        if (!is_paused) continue;
        if (!may_go_on && control_vif.reset === 0)
          `uvm_error("pause_held_until_resume",
                     "expected a pause until somebody ends it, actual an end")
        is_paused = 0;
        time_paused += $realtime - paused_at;
        `uvm_info("pause_ended", $sformatf("after %0t, %0t after its reason",
            $realtime - paused_at, $realtime - failure_report_time), UVM_LOW)
      end
      forever begin
        @(posedge control_vif.resumes_training);

        // Registers before the PHY guarantee this, not the PHY
        if (control_vif.is_paused !== 1)
          `uvm_error("resume_needs_pause",
                     "expected the bit to rise in a pause alone, actual none")
        if (!is_paused) continue;
        go_on(1);
        await_start("pause_ends");
      end
      watch_time();
    join
  endtask

  local function void note_pause();
    judging_log::note(get_name());
    pauses_seen++;
    is_paused = 1;
    paused_at = $realtime;
    may_go_on = 0;
    if (has_paused || last_request != step_to_stop_in())
      `uvm_error("pause_at_requested_step", $sformatf(
          "expected one pause after %s, actual after %s%s",
          step_to_stop_in().name(), last_request.name(),
          has_paused ? ", again" : ""))
    has_paused = 1;
  endfunction

  local task await_start(string rule_id);
    fork
      begin
        fork
          wait (!is_paused);
          #(LONGEST_START);
        join_any
        disable fork;
      end
    join
    if (is_paused)
      `uvm_error(rule_id, $sformatf(
          "expected the training to go on within %0t, actual not",
          LONGEST_START))
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("pauses_summary", $sformatf(
        {"%0d pauses, %0d of them ended, %0d messages of the remote's tests ",
         "responses and %0d timeouts of a state checked"}, pauses_seen,
        continuation_seen, tests_served, times_judged), UVM_LOW)
  endfunction
endclass
