// Software tunes the link and ends a training, or the remote ends one while
// software is active. The design has to end the training with the handshake,
// and the next one succeeds
class software_end_test extends software_tuning_test;
  localparam int unsigned EPISODES = 3;

  // Software continues its tests until it ends the training
  localparam int unsigned JOBS_ENOUGH = 1000;

  // Steps with work for software. Each seed ends the training in one of
  // them
  localparam training_state_e STEPS[] = '{
      StateMbTrainValVref, StateMbTrainDataVref, StateMbTrainValTrainCenter,
      StateMbTrainValTrainVref, StateMbTrainDataTrainCenter1, StateMbTrainDataTrainVref,
      StateMbTrainRxDeskew, StateMbTrainDataTrainCenter2};
  local int unsigned attempts_abandoned;
  localparam int unsigned ABORT_PERCENT = 70;
  localparam realtime QUIET = 2us;

  // Far more than a run needs, so that only a blocked run reaches it
  localparam time LONGEST_RUN = 60ms;

  // "A failure exits to TRAINERROR", with no time in the spec. This is short
  // against the 8 ms that a state may last
  localparam realtime LONGEST_END = 5us;

  `uvm_component_utils(software_end_test)

  local int unsigned aborts_out_of_place;

  covergroup ends with function sample(bit is_by_software, bit is_in_job,
                                       training_state_e state);
    option.per_instance = 1;
    option.comment = "TRAIN-12, a training that software gives up";
    by_software: coverpoint is_by_software;
    in_job: coverpoint is_in_job iff (is_by_software);
    in_state: coverpoint state iff (is_by_software) {
      bins steps[] = {StateMbTrainValVref, StateMbTrainDataVref,
                      StateMbTrainValTrainCenter, StateMbTrainValTrainVref,
                      StateMbTrainDataTrainCenter1, StateMbTrainDataTrainVref,
                      StateMbTrainRxDeskew, StateMbTrainDataTrainCenter2};
    }
  endgroup

  covergroup out_of_place with function sample(bit is_in_calibration);
    option.per_instance = 1;
    option.comment = "An abort in RXCLKCAL, where software has no work";
    aborted: coverpoint is_in_calibration {bins there = {1};}
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ends = new();
    out_of_place = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(LONGEST_RUN);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      end_link();
      case (i == 0 ? 0 : $urandom_range(2))
        0: abandon_training();
        1: end_from_remote();
        2: abort_steps();
      endcase
      bring_up_link();
      exchange_data();
    end
  endtask

  // Design may be in the previous step or already in the next one. A
  // training completes if software has no more work once the remote is in the
  // step
  local task abandon_training();
    int unsigned failed_before = env.training_ends.trainings_failed;
    int unsigned turn = $get_initial_random_seed() + attempts_abandoned++;
    training_state_e step = STEPS[turn % STEPS.size()];
    env.software.fails_in_job = $urandom_range(1);
    env.software.jobs_before_failure = JOBS_ENOUGH;
    start_training();
    wait (env.remote.status.state inside {step, StateLinkInit});
    env.software.jobs_before_failure = 1;
    wait (env.software.jobs_before_failure < 0 ||
          env.remote.status.state == StateLinkInit);
    if (env.software.jobs_before_failure >= 0) begin
      env.software.jobs_before_failure = -1;
      return;
    end
    `uvm_info("training_abandoned", $sformatf("in %s, in a job 0b%0b",
        env.remote.status.state.name(), env.software.fails_in_job), UVM_LOW)
    ends.sample(1, env.software.fails_in_job,
                training_state_e'(control_vif.training_step));
    fork
      begin
        fork
          wait (env.training_ends.trainings_failed > failed_before);
          #(LONGEST_END);
        join_any
        disable fork;
      end
    join
    if (env.training_ends.trainings_failed == failed_before)
      `uvm_error("software_fail_ends", $sformatf(
          "expected TRAINERROR within %0t of software's word", LONGEST_END))
    wait (env.remote.status.state inside {StateReset, StateLinkInit, StateActive});
  endtask

  // Abort ends a step and never the training. An abort without an active
  // software step must not end the next step
  local task abort_steps();
    int unsigned failed_before = env.training_ends.trainings_failed;
    int unsigned jobs_before = env.software.jobs_run;
    int unsigned results_before = env.software.local_results;
    int unsigned dropped_before = env.software_steps.results_dropped;
    int unsigned aborts_before = aborts_out_of_place;
    env.software.abort_percent = ABORT_PERCENT;
    start_training();
    fork
      begin
        fork
          abort_out_of_place();
          wait (env.remote.status.state == StateLinkInit ||
                env.training_ends.trainings_failed > failed_before);
        join_any
        wait (env.remote.status.state == StateLinkInit ||
              env.training_ends.trainings_failed > failed_before);
        disable fork;
      end
    join
    env.software.abort_percent = 0;

    // Completed training has passed through RXCLKCAL
    if (aborts_out_of_place == aborts_before)
      `uvm_error("abort_outside_training_requested",
                 "expected an abort in RXCLKCAL, actual none")
    if (env.training_ends.trainings_failed > failed_before)
      `uvm_error("abort_does_not_end_training",
                 "expected the link up after the aborts, actual TRAINERROR")

    // Software reads the remaining results first
    #(QUIET);
    wait (control_vif.software_result_valid === 0);
    judge_results(env.software.jobs_run - jobs_before -
                  (env.software_steps.results_dropped - dropped_before),
                  env.software.local_results - results_before);
  endtask

  // Software gets no result of a test that it aborted
  local function void judge_results(int wanted, int actual);
    if (actual != wanted)
      `uvm_error("aborted_result_dropped", $sformatf(
          "expected %0d results, actual %0d", wanted, actual))
  endfunction

  local task abort_out_of_place();

    // Wait on a function call isn't sensitive to the variables that the
    // function reads
    while (!env.software_steps.is_in(StateMbTrainRxClkCal)) @(control_vif.cb);
    out_of_place.sample(env.software_steps.is_in(StateMbTrainRxClkCal));
    env.software.abort();
    aborts_out_of_place++;
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("aborts_outside_training", $sformatf("%0d given in RXCLKCAL",
                                               aborts_out_of_place), UVM_LOW)
  endfunction

  local task end_from_remote();
    message_spoiler spoiler = env.remote.messages.spoiler;
    training_state_e state =
        training_state_e'($urandom_range(32'(StateMbTrainDataTrainCenter2),
                                         32'(StateMbTrainValTrainCenter)));
    spoiler.leaves_end_unanswered = 0;
    spoiler.arm(MessageFaultTrainingEnded, state);
    start_training();

    // Software randomizes its jobs again, so the state may have fewer messages
    // than last time. The training then completes
    wait (spoiler.has_struck || env.remote.status.state == StateLinkInit);
    if (!spoiler.has_struck) begin
      spoiler.disarm();
      return;
    end
    ends.sample(0, 0, state);
    `uvm_info("remote_abandoned_training", state.name(), UVM_LOW)
    wait (env.remote.status.state == StateReset);
    spoiler.disarm();
  endtask
endclass
