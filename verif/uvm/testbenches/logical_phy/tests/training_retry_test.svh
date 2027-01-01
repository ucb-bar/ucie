// Trainings fail several times in a row, and a register defines how often the
// design may restart automatically. The remote ends the training, stays silent,
// receives no clock, or has incompatible parameters. Software, the local
// Adapter or only the remote requests the training. The remote may also request
// one between two attempts, which doesn't affect the count. In the end the link
// comes up
class training_retry_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 7;
  localparam int unsigned RETRIES_MOST = 3;
  localparam int unsigned FAILURES_MOST = 4;

  // One episode of each run uses all retries of a larger count, and in another
  // one the register holds far more retries than there are failures
  localparam int unsigned COUNT_LEAST = 4;
  localparam int unsigned COUNT_MOST = 40;
  localparam int unsigned REGISTER_MOST = 1023;
  localparam time LONGEST_RUN = 60ms;
  localparam int unsigned PAUSE_NS_MOST = 1500;
  localparam int unsigned TRIGGERS = 3;
  localparam int unsigned RESET_PERCENT = 33;
  localparam realtime PIN_SETTLES = 5ns;

  typedef enum int {TrainingTriggerAdapter, TrainingTriggerSoftware,
      TrainingTriggerRemote} training_trigger_e;
  typedef enum int {
      TrainingFailureRemoteTrainError, TrainingFailureRemoteSilent, TrainingFailureClockFailed,
          TrainingFailureParameterMismatch} training_failure_e;

  // Incompatible parameters end all attempts immediately
  local bit is_fatal_allowed;

  // 1 if each failure has to occur early, because the episode has many of them
  local bit fails_early;
  local bit starts_once;

  local sideband_cut_watch end_requests;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  `uvm_component_utils(training_retry_test)

  covergroup episodes with function sample(
      training_trigger_e trigger, int unsigned amount, int unsigned failures,
      bit remote_starts, bit has_reset);
    option.per_instance = 1;
    option.comment = "attempts to train for one trigger";
    asked: coverpoint trigger;
    allowed: coverpoint amount {
      bins amounts[] = {[0:RETRIES_MOST]};
      bins used_up = {[COUNT_LEAST:COUNT_MOST]};
      bins hardly_used = {[COUNT_MOST + 1:REGISTER_MOST]};
    }
    failed: coverpoint failures {
      bins counts[] = {[0:FAILURES_MOST]};
      bins many = {[FAILURES_MOST + 1:COUNT_MOST + 1]};
    }
    with_remote: coverpoint remote_starts;
    from_reset: coverpoint has_reset;
    asked_from: cross asked, from_reset {
      // Adapter starts a training on its own only after a link went down
      ignore_bins no_link_before = binsof(asked) intersect {TrainingTriggerAdapter} &&
                                   binsof(from_reset) intersect {1};
    }
    ways: cross asked, allowed, failed {
      ignore_bins no_such_row = binsof(allowed.used_up) ||
                                binsof(allowed.hardly_used) ||
                                binsof(failed.many);
    }
    long_ways: cross asked, allowed iff (amount > RETRIES_MOST) {
      ignore_bins short_ones = binsof(allowed.amounts);
    }
  endgroup

  covergroup causes with function sample(training_failure_e cause, training_state_e state,
                                         training_trigger_e trigger);
    option.per_instance = 1;
    option.comment = "what made an attempt fail";
    made_by: coverpoint cause;
    asked: coverpoint trigger;
    made_and_asked: cross made_by, asked {
      // No side would start the training
      ignore_bins nobody = binsof(made_by) intersect {TrainingFailureRemoteSilent} &&
                           binsof(asked) intersect {TrainingTriggerRemote};
    }
    in_state: coverpoint state iff (cause == TrainingFailureRemoteTrainError) {
      bins states[] = {[StateSbInit:StateMbTrainLinkSpeed]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    episodes = new();
    causes = new();
  endfunction

  // Remote may assume that the training continues and end it while the
  // design already sends the pattern of its next attempt
  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(LONGEST_RUN);
    end_requests = sideband_cut_watch::type_id::create("end_requests", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    cut_message_catcher catcher =
        cut_message_catcher::type_id::create("catcher");
    super.connect_phase(phase);
    env.sideband.packet_port.connect(end_requests.analysis_export);
    catcher.watch = end_requests;
    uvm_report_cb::add(null, catcher);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  // Successful link clears the failure count, so the next training has all
  // its attempts again. The seed selects the initiator of these two and then
  // covers all other cases, so that twelve consecutive seeds contain each of
  // them
  virtual task run_stimulus();
    training_trigger_e trigger = training_trigger_e'($get_initial_random_seed() % TRIGGERS);
    int unsigned amount = $urandom_range(RETRIES_MOST, 1);
    env.training_retries.judges_silence = 1;
    super.run_stimulus();
    fork
      start_only_when_needed();
    join_none
    is_fatal_allowed = 0;
    run_episode(trigger, amount, $urandom_range(amount, 1), 0);
    run_episode(trigger, amount, amount + 1, 0);
    is_fatal_allowed = 1;
    for (int unsigned i = 0; i < EPISODES - 2; i++) begin
      int unsigned turn = $get_initial_random_seed() * (EPISODES - 2) + i;
      trigger = training_trigger_e'(turn % TRIGGERS);
      run_episode(trigger, turn / TRIGGERS % (RETRIES_MOST + 1),
                  turn / TRIGGERS / (RETRIES_MOST + 1) % (FAILURES_MOST + 1),
                  trigger != TrainingTriggerAdapter && happens(RESET_PERCENT));
    end
    trigger = training_trigger_e'($urandom_range(TRIGGERS - 1));
    is_fatal_allowed = 0;
    fails_early = 1;
    amount = $urandom_range(COUNT_MOST, COUNT_LEAST);
    run_episode(trigger, amount, amount + 1, 0);
    trigger = training_trigger_e'($urandom_range(TRIGGERS - 1));
    run_episode(trigger, $urandom_range(REGISTER_MOST, COUNT_MOST + 1),
                FAILURES_MOST, 0);
    fails_early = 0;
  endtask

  local task run_episode(training_trigger_e trigger, int unsigned amount,
                         int unsigned failures, bit has_reset);
    int unsigned failed_before, due_before;

    // First two episodes contain no pattern of the remote that could
    // replace a retry of the design
    bit is_plain = !is_fatal_allowed;
    bit remote_starts = trigger == TrainingTriggerRemote || !is_plain && $urandom_range(1);
    take_down();
    if (has_reset) testbench_clock_vif.apply_reset();
    else if (trigger != TrainingTriggerAdapter) leave_to_reset();
    control_vif.retry_amount = amount;
    failed_before = env.training_ends.trainings_failed;
    due_before = env.training_retries.escalations_due;
    starts_once = trigger == TrainingTriggerRemote && (is_plain || $urandom_range(1));
    `uvm_info("link_error_episode", $sformatf("%s, %0d retries, %0d failures%s%s",
        trigger.name(), amount, failures,
        starts_once ? ", the remote starts once" :
        remote_starts ? ", the remote starts too" : "",
        has_reset ? ", after a reset" : ""), UVM_LOW)
    episodes.sample(trigger, amount, failures, remote_starts, has_reset);
    cfg.remote.starts_training = remote_starts;
    fork
      repeat (failures) fail_training(trigger);
      request_training(trigger, failed_before);
    join
    starts_once = 0;
    cfg.remote.starts_training = 0;
    judge_count(env.training_ends.trainings_failed - failed_before,
                env.training_retries.escalations_due - due_before);
    exchange_data();
  endtask

  local task take_down();
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    randcase
      1: begin
        end_link();
        return;
      end
      1: change.goal = RequestLinkReset;
      1: change.goal = RequestDisabled;
    endcase
    change.start(env.adapter.sequencer);
    wait (env.remote.status.state == StateReset);
  endtask

  // Remote stays silent when the design has to retry automatically, so that
  // its pattern doesn't hide a missing retry
  local task start_only_when_needed();
    forever begin
      @(control_vif.link_state);

      // From SBINIT the design may be in TRAINERROR for only one or two cycles
      if (control_vif.link_state !== TRAINERROR_CODE) continue;
      #(PIN_SETTLES);
      if (starts_once)
        cfg.remote.starts_training = !env.training_retries.is_to_retry;
    end
  endtask

  local task request_training(training_trigger_e trigger, int unsigned failed_before);
    if (trigger == TrainingTriggerSoftware) start_training();

    // The Adapter requests Active once the training is complete, or after RDI
    // went down
    if (trigger != TrainingTriggerAdapter)
      wait (env.remote.status.state == StateLinkInit ||
            env.training_ends.trainings_failed > failed_before);
    bring_up_link();
  endtask

  // RDI reports only the last attempt of a trigger. An attempt may fail without
  // a planned cause, because the dies can be out of step after the previous one
  local function void judge_count(int unsigned actual, int unsigned wanted);
    if (actual != wanted)
      `uvm_error("errors_on_rdi", $sformatf(
          "expected LinkError %0d times, actual %0d", wanted, actual))
  endfunction

  // One attempt, which ends with the design back in RESET. An attempt that
  // succeeds before its planned failure ends the episode, and no fault may
  // remain in that case
  local task fail_training(training_trigger_e trigger);
    training_failure_e cause;
    training_state_e state;
    if (control_vif.link_state === ACTIVE_CODE) return;

    // Silent remote can't be the initiator
    if (!std::randomize(cause) with {
      trigger == TrainingTriggerRemote -> cause != TrainingFailureRemoteSilent;
      !is_fatal_allowed -> cause != TrainingFailureParameterMismatch;
      fails_early -> cause == TrainingFailureRemoteTrainError;
    })
      `uvm_fatal("randomize_failed", "no legal value of cause")
    if (!std::randomize(state) with {
      state inside {[StateSbInit:StateMbTrainLinkSpeed]};
      fails_early -> state inside {[StateMbInitParam:StateMbInitRepairClk]};
    })
      `uvm_fatal("randomize_failed", "no legal value of state")
    if (cause == TrainingFailureRemoteSilent) env.remote.hold_in_reset(1);
    if (cause == TrainingFailureClockFailed) env.to_remote.faults.broken.clock_p = 1;
    if (cause == TrainingFailureParameterMismatch) cfg.remote.answers_parameter_mismatch = 1;
    wait (control_vif.link_state === SBINIT_CODE);
    if (cause != TrainingFailureRemoteTrainError) causes.sample(cause, state, trigger);
    `uvm_info("training_failure", $sformatf("%s, %s", cause.name(), state.name()), UVM_LOW)
    if (cause == TrainingFailureRemoteTrainError) state_to_abandon(state, trigger);
    wait (control_vif.link_state inside {TRAINERROR_CODE, ACTIVE_CODE});
    env.remote.hold_in_reset(0);
    env.to_remote.faults.broken.clock_p = 0;
    cfg.remote.answers_parameter_mismatch = 0;
    wait (control_vif.link_state inside {RESET_CODE, ACTIVE_CODE});
  endtask

  local task state_to_abandon(training_state_e state, training_trigger_e trigger);
    wait (env.remote.status.state == state ||
          control_vif.link_state inside {TRAINERROR_CODE, ACTIVE_CODE});
    #($urandom_range(PAUSE_NS_MOST, 1) * 1ns);
    if (control_vif.link_state inside {TRAINERROR_CODE, ACTIVE_CODE}) return;
    causes.sample(TrainingFailureRemoteTrainError, env.remote.status.state, trigger);
    -> env.remote.messages.spoiler.abandons_training;
  endtask
endclass
