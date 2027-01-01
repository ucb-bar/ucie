// After a training that failed without another retry, software can read whether
// a state timed out. The expected value is derived from the time since the
// design entered the state. This time ends with the first request to end the
// training, whether or not that request gets a response
class failure_cause_checker extends uvm_subscriber #(sideband_packet);
  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // Spec allows a timeout of up to 1.5 times the nominal value
  localparam real LATEST_SHARE = 1.5;

  // Time from the timeout to the report, including the delay of the timer
  // behind the state
  localparam realtime SLACK = 100ns;

  realtime residency_limit;

  int unsigned timeouts_judged;
  int unsigned others_judged;
  int unsigned not_judged;

  local virtual control_if control_vif;
  local realtime entered_at;
  local logic [3:0] state;
  local training_state_e step;
  local bit was_paused;

  // Time since one side requested the end of this training
  local bit is_end_requested;
  local realtime waited_until_end;

  `uvm_component_utils(failure_cause_checker)

  covergroup failures with function sample(logic [3:0] state, bit by_timeout,
                                           training_state_e step);
    option.per_instance = 1;
    option.comment = "Error Log 1, State Timeout Occurred";
    failed_in: coverpoint state {bins states[] = {[1:6]};}
    cause: coverpoint by_timeout;
    timed_out_in: coverpoint step iff (by_timeout) {
      bins steps[] = {[StateSbInit:StateLinkInit], StatePhyRetrain};
    }

    // Spec has no time limit in ACTIVE
    all: cross failed_in, cause {
      ignore_bins no_limit = binsof(failed_in) intersect {ACTIVE_CODE} &&
                             binsof(cause) intersect {1};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    failures = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern || is_end_requested ||
        t.message != SidebandMsgTrainErrorEntryReq ||
        control_vif.link_state === RESET_CODE) return;
    is_end_requested = 1;
    waited_until_end = t.start_time - entered_at;
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(control_vif.link_state or control_vif.training_step);

        // Report may occur with the transition to TRAINERROR or after it
        if (control_vif.link_state === TRAINERROR_CODE) continue;
        if (control_vif.link_state === RESET_CODE) is_end_requested = 0;
        if (is_end_requested) continue;
        entered_at = $realtime;
        state = control_vif.link_state;
        step = training_state_e'(control_vif.training_step);
        was_paused = 0;
      end
      forever begin
        @(control_vif.cb);
        if (control_vif.cb.is_paused === 1) was_paused = 1;
      end
      watch_errors();
      watch_timeout_event();
    join
  endtask

  local task watch_errors();
    bit had_error;
    forever begin
      @(control_vif.cb);
      if (control_vif.cb.has_fatal_error === 1 && !had_error &&
          control_vif.cb.reset === 0) judge();
      had_error = control_vif.cb.has_fatal_error === 1;
    end
  endtask

  local function void judge();
    realtime waited = is_end_requested ? waited_until_end :
                                     $realtime - entered_at;
    bit is_timed_out = waited >= residency_limit - SLACK &&
                       state != ACTIVE_CODE;
    if (was_paused || state === RESET_CODE) begin
      not_judged++;
      return;
    end
    failures.sample(state, is_timed_out, step);
    judging_log::note(get_name());
    if (is_timed_out) timeouts_judged++;
    else others_judged++;

    // Request and the report must follow soon after the timeout
    if (is_timed_out && waited > residency_limit * LATEST_SHARE + SLACK)
      `uvm_error("timeout_ends_training", $sformatf(
          "expected state %0d to end within %0t, actual %0t", state,
          residency_limit * LATEST_SHARE, waited))
    if (control_vif.cb.failed_by_timeout !== is_timed_out)
      `uvm_error("timeout_is_the_reason", $sformatf(
          "expected %0d for a failure in state %0d after %0t, actual 0b%b",
          is_timed_out, state, waited, control_vif.cb.failed_by_timeout))
  endfunction

  local task watch_timeout_event();
    int unsigned clocks;
    forever begin
      @(control_vif.cb);
      clocks = control_vif.cb.sideband_timeout_event === 1 ? clocks + 1 : 0;
      if (clocks == 2)
        `uvm_error("event_lasts_one_clock",
                   "expected one clock of a sideband timeout, actual more")
    end
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("failure_causes_summary", $sformatf(
        "%0d timeouts, %0d other causes and %0d not checked", timeouts_judged,
        others_judged, not_judged), UVM_LOW)
  endfunction
endclass
