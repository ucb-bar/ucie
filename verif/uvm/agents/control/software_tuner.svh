// Software that tunes through the registers. Software reads the status,
// performs the one pending action and writes the response, each after a delay.
// Requests of the remote have priority because the remote has a time limit
class software_tuner extends uvm_component;
  localparam int unsigned LONGEST_ACCESS = 60;
  localparam int unsigned JOBS_MOST = 3;
  localparam int unsigned PHASES = 3;
  localparam int unsigned REPEAT_PERCENT = 40;
  localparam int unsigned REPEATS_MOST = 3;
  localparam int unsigned AHEAD_PERCENT = 40;

  bit is_running;

  // Minimum number of jobs in each step
  int unsigned jobs_least;

  // Setup uses the same phase as the job in steps that have both
  bit keeps_phase;

  // Each step ends at the time limit that software programmed
  bit uses_watermark;

  // Number of further jobs before software aborts the training, or -1 for no
  // abort. The abort occurs during the last job or replaces the next one
  int jobs_before_failure = -1;
  bit fails_in_job;

  // Percentage of steps that software aborts, before a job, with a job that
  // hasn't started, or during a test
  int unsigned abort_percent;

  // Percentage of the remote's sweeps for which software writes the continue
  // command and the end command back to back
  int unsigned contradicts_percent;
  int unsigned contradictions;
  localparam int unsigned LONGEST_IN_TEST = 1500;

  // Phase that the last accepted job requested
  bit [1:0] job_phase;
  bit job_is_sweep;

  int unsigned jobs_run;
  int unsigned jobs_queued_before;
  int unsigned local_results;
  int unsigned remote_results;
  int unsigned phases_set;
  int unsigned calibrations;

  local logic [4:0] step;
  local int unsigned jobs_left;
  local int unsigned repeats_left;
  local bit abort_requested;
  local bit has_aborted;
  local bit leaves_job;

  // Next job is written while the previous one still runs
  local bit is_job_queued_before;

  virtual control_if control_vif;

  `uvm_component_utils(software_tuner)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "the pins of the tuner are missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      follow_register();
    join_none
    forever begin
      repeat ($urandom_range(LONGEST_ACCESS, 1)) @(control_vif.cb);
      if (is_running && control_vif.cb.reset === 0) take_turn();
    end
  endtask

  // Counts the jobs that the design accepts. A job that software left pending
  // behind an abort is removed once the step ends and isn't counted, because no
  // test may result from it
  local task follow_register();
    logic [4:0] job_step;
    bit is_aborted;
    forever begin
      @(control_vif.cb);
      if (control_vif.cb.tuner_step !== job_step) begin
        job_step = control_vif.cb.tuner_step;
        is_aborted = 0;
        if (leaves_job || is_job_queued_before) control_vif.cb.software_job_valid <= 0;
        leaves_job = 0;
        is_job_queued_before = 0;
      end
      if (control_vif.cb.software_job_taken === 1 &&
          control_vif.cb.software_job_refused !== 1) begin
        job_phase = control_vif.cb.software_job_phase;
        job_is_sweep = control_vif.cb.software_job_is_sweep;
      end
      if (is_job_queued_before && control_vif.cb.software_job_taken === 1) begin
        control_vif.cb.software_job_valid <= 0;
        is_job_queued_before = 0;
      end
      if (control_vif.cb.software_abort === 1) is_aborted = 1;
      if (control_vif.cb.software_job_taken === 1 &&
          control_vif.cb.software_job_refused !== 1 && !is_aborted) jobs_run++;
    end
  endtask

  local task take_turn();
    if (control_vif.cb.tuner_step !== step) begin
      step = control_vif.cb.tuner_step;
      jobs_left = $urandom_range(JOBS_MOST, jobs_least);
      repeats_left = $urandom_range(REPEATS_MOST);
      abort_requested = 0;
      has_aborted = 0;
      if (abort_percent > 0) abort_requested = $urandom_range(99) < abort_percent;
    end
    if (control_vif.cb.software_phase_requested === 1) begin
      phases_set++;
      control_vif.cb.software_phase_done <= 1;
      @(control_vif.cb);
      control_vif.cb.software_phase_done <= 0;
    end else if (control_vif.cb.software_calibration_requested === 1) begin
      calibrations++;
      control_vif.cb.software_calibration_done <= 1;
      @(control_vif.cb);
      control_vif.cb.software_calibration_done <= 0;
    end else if (control_vif.cb.software_result_valid === 1) take_result();
    else if (control_vif.cb.software_sweep_waits === 1) answer_sweep();
    else if (control_vif.cb.software_waits_for_job === 1) run_step();
  endtask

  local task take_result();
    if (control_vif.cb.software_result_is_remote === 1) remote_results++;
    else local_results++;
    control_vif.cb.software_takes_result <= 1;
    @(control_vif.cb);
    control_vif.cb.software_takes_result <= 0;
  endtask

  // Remote's sweep continues for some more steps or ends
  local task answer_sweep();
    if ($urandom_range(99) < contradicts_percent) begin
      contradictions++;
      control_vif.cb.software_repeat <= 1;
      finish();
      control_vif.cb.software_repeat <= 0;
      return;
    end
    if (uses_watermark) return;
    if (repeats_left > 0 && $urandom_range(99) < REPEAT_PERCENT) begin
      repeats_left--;
      control_vif.cb.software_repeat <= 1;
      @(control_vif.cb);
      control_vif.cb.software_repeat <= 0;
    end else finish();
  endtask

  local task run_step();
    if (has_aborted || is_job_queued_before) return;
    if (jobs_before_failure == 0) abandon_handshake();
    else if (abort_requested && jobs_left <= 1) abort_step();
    else if (jobs_left > 0) run_job();
    else if (!uses_watermark) finish();
  endtask

  local task finish();
    control_vif.cb.software_finish <= 1;
    @(control_vif.cb);
    control_vif.cb.software_finish <= 0;
  endtask

  // Job that stays in the register after the abort must not run
  local task abort_step();
    abort_requested = 0;
    case ($urandom_range(2))
      0: abort();
      1: begin
        write_job();
        repeat ($urandom_range(3)) @(control_vif.cb);
        leaves_job = 1;
        abort();
      end
      2: begin
        jobs_left = 1;
        run_job();
        repeat ($urandom_range(LONGEST_IN_TEST)) @(control_vif.cb);
        if (control_vif.cb.tuner_step === step) abort();
      end
    endcase
  endtask

  task abort();
    has_aborted = 1;
    control_vif.cb.software_abort <= 1;
    @(control_vif.cb);
    control_vif.cb.software_abort <= 0;
  endtask

  local task abandon_handshake();
    control_vif.cb.software_fail <= 1;
    @(control_vif.cb);
    control_vif.cb.software_fail <= 0;
    jobs_before_failure = -1;
  endtask

  local task write_job();
    control_vif.cb.software_job_valid <= 1;
    control_vif.cb.software_job_is_sweep <= $urandom_range(1);
    control_vif.cb.software_job_phase <=
        keeps_phase ? 0 : $urandom_range(PHASES - 1);
    control_vif.cb.software_job_step <= step;
  endtask

  // Results of the last job that software reports to the remote. Two
  // consecutive draws returned the same number in one simulator
  local function void write_edges();
    bit [15:0] edges = 16'($urandom());
    control_vif.software_left_edge <= edges[7:0];
    control_vif.software_right_edge <= edges[15:8];
  endfunction

  local task write_answer_early();
    jobs_left--;
    jobs_queued_before++;
    write_job();
    is_job_queued_before = 1;
  endtask

  // Register holds the job until the design accepts it or the step ends
  local task run_job();
    jobs_left--;
    write_job();
    write_edges();
    do @(control_vif.cb);
    while (control_vif.cb.software_job_taken !== 1 && control_vif.cb.tuner_step === step &&
           control_vif.cb.software_phase_requested !== 1);
    control_vif.cb.software_job_valid <= 0;
    @(control_vif.cb);
    if (jobs_left > 0 && jobs_before_failure < 0 && !abort_requested &&
        control_vif.cb.software_phase_requested !== 1 && control_vif.cb.tuner_step === step &&
        $urandom_range(99) < AHEAD_PERCENT) write_answer_early();
    if (jobs_before_failure > 0) jobs_before_failure--;
    if (jobs_before_failure == 0 && fails_in_job) begin
      repeat ($urandom_range(LONGEST_ACCESS)) @(control_vif.cb);
      abandon_handshake();
    end
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (!is_running) return;
    `uvm_info("software_tuner_summary", $sformatf(
        {"%0d jobs, %0d written ahead, %0d own results, %0d of the remote, ",
         "%0d phases, %0d calibrations"},
        jobs_run, jobs_queued_before, local_results, remote_results, phases_set,
        calibrations), UVM_LOW)
  endfunction
endclass
