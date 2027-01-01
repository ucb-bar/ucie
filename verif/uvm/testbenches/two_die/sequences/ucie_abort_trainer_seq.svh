// Software cancels a job. It starts a test or a sweep, aborts it at any time
// and thereby leaves the step. The remote has to tolerate this, and a result of
// the job must not appear in a later step.
class ucie_abort_trainer_seq extends ucie_trainer_seq;
  localparam ltsm_state_e TESTED [] = '{
    LtsmStateValVref, LtsmStateDataVref, LtsmStateValTrainCenter, LtsmStateValTrainVref,
    LtsmStateDataTrainCenter1, LtsmStateDataTrainVref, LtsmStateRxDeskew,
    LtsmStateDataTrainCenter2};

  // Test takes one to two times this long at the lowest rate
  localparam int      MAX_IN_NS = 3000;
  localparam int      SOON_NS   = 300;
  localparam realtime END_LIMIT = 20us;

  // End of the step is one message, which waits for at most a few others
  localparam realtime LEAVE_TIME = 2us;

  // First message of a test of each kind
  localparam string   POINT_STARTS [] = '{
    "Start Rx Init D to C point test req",
    "Start Tx Init D to C point test req"};
  localparam string   SWEEP_STARTS [] = '{
    "Start Rx Init D to C eye sweep req",
    "Start Tx Init D to C eye sweep req"};

  // Progress of the job, as read by software, at the time of the abort
  typedef enum int {AbortTargetNoJob, AbortTargetWaitingJob, AbortTargetRunningTest} abort_target_e;

  local int unsigned aborts;
  local int unsigned late_jobs;

  `uvm_object_utils(ucie_abort_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    super.body();
    `uvm_info("test_aborts", $sformatf("%s aborted %0d jobs, %0d followed by another one",
      log.get_name(), aborts, late_jobs), UVM_LOW)
  endtask

  virtual task train(ltsm_state_e state);
    realtime       start;
    uvm_reg_data_t sts;
    abort_target_e dropped;
    bit            late_job;
    training_job_e kind    = $urandom_range(1) ? TrainingJobPointTest : TrainingJobEyeSweep;
    int            wait_ns = $urandom_range($urandom_range(1) ? MAX_IN_NS : SOON_NS);
    if (!(state inside {TESTED})) return;
    empty_queue(state, 1);
    if ($urandom_range(3) == 0) return;
    submit_job(state, kind, ClockPhaseCenter);
    #(wait_ns * 1ns);
    read_word(TRAIN_CTRL, sts);
    dropped = !field_of(sts, TRAIN_CTRL, "train_sts_job_busy") ? AbortTargetNoJob :
              field_of(sts, TRAIN_CTRL, "train_sts_rx_hold") ||
              field_of(sts, TRAIN_CTRL, "train_sts_tx_hold") ? AbortTargetRunningTest :
                                                               AbortTargetWaitingJob;
    start = $realtime;
    pulse_field(TRAIN_CTRL, "train_ctrl_abort");
    `uvm_info("test_aborts", $sformatf("%s aborts %s in %s after %0d ns, %s",
      log.get_name(), kind.name(), state.name(), wait_ns, dropped.name()),
      UVM_LOW)
    aborts++;

    // Injected fault for this rule needs a late job in each step
    late_job = $urandom_range(1) || $test$plusargs("LATE_JOB");
    if (late_job) begin
      submit_job(state, kind == TrainingJobPointTest ? TrainingJobEyeSweep : TrainingJobPointTest,
                 ClockPhaseCenter);
      late_jobs++;
    end
    wait_for_end(state);
    wait_for_leave(state, start, dropped);
    if (late_job) check_no_start(state, kind, start);

    // Job that ended before the abort still counts
    empty_queue(state, 0);
  endtask

  // Job written after the abort is too late for this step. It is of the other
  // kind than the aborted one, whose test may just have started.
  local function void check_no_start(
    ltsm_state_e state, training_job_e kind, realtime start
  );
    string starts [];
    starts = kind == TrainingJobPointTest ? SWEEP_STARTS : POINT_STARTS;
    foreach (starts[i])
      if (log.sent_since(starts[i], start))
        `uvm_error("abort_job", $sformatf(
          "expected no test in %s after the abort, actual %s", state.name(),
          starts[i]))
  endfunction

  local task wait_for_end(ltsm_state_e state);
    uvm_reg_data_t sts;
    realtime       start = $realtime;
    bit            busy  = 1;
    while (busy && !log.taken_down && $realtime - start < END_LIMIT) begin
      read_word(TRAIN_CTRL, sts);
      busy = field_of(sts, TRAIN_CTRL, "train_sts_job_busy");
      serve_partner(sts);
    end
    if (busy && !log.taken_down)
      `uvm_error("abort_busy", $sformatf(
        "expected the job of %s over %0.0f us after its abort, it is busy",
        state.name(), END_LIMIT / 1us))
  endtask

  // Abort drops the job and leaves the step, however far the job had
  // progressed. A sweep on the link ends together with the remote, which has no
  // time limit for it, so only a die that waits for the next job is judged. No
  // finish follows in either case, as the abort alone has to be sufficient.
  local task wait_for_leave(
    ltsm_state_e state, realtime start, abort_target_e dropped
  );
    string         step  = {"MBTRAIN.", step_name(state)};
    realtime       ended = $realtime;
    realtime       waits = 0;
    uvm_reg_data_t sts;
    bit            has_left_state;
    left_step = 1;
    do begin
      has_left_state = log.sent_since({step, " end req"}, start) ||
             log.sent_since({step, " done req"}, start);
      read_word(TRAIN_CTRL, sts);
      if (!field_of(sts, TRAIN_CTRL, "train_sts_waiting_for_job")) waits = 0;
      else if (waits == 0) waits = $realtime;
      serve_partner(sts);
    end while (!has_left_state && !log.taken_down &&
               $realtime - ended < END_LIMIT &&
               (waits == 0 || $realtime - waits < LEAVE_TIME));
    if (!has_left_state && !log.taken_down)
      `uvm_error("abort_stays", $sformatf(
        "expected the request to end %s after the abort of %s, actual none, %s",
        step, dropped.name(),
        waits > 0 ? "the die waits for a job" : "the die is busy"))
  endtask

  local task empty_queue(ltsm_state_e state, bit none_of_ours);
    test_result_t result;
    do begin
      take_result(result);
      if (result.valid && !result.remote && none_of_ours)
        `uvm_error("abort_result", $sformatf(
          "expected no result before a job in %s, actual one for Lanes 0x%0h",
          state.name(), result.lanes))
    end while (result.valid && !log.taken_down);
  endtask
endclass
