// Software writes new values into its timers while the link is up, from much
// shorter to much longer ones, all different from each other. Then the
// following training or the following exit reaches these limits. Each limit has
// to use the current value of its own register
class timer_change_test extends message_fault_test;
  localparam int unsigned CHANGES = 5;

  // Longer than any state with the fastest remote
  localparam int unsigned SHORTEST = 24000;
  localparam int unsigned SHORT_MOST = 100000;

  // 3 ms, which limits the run time, and the maximum value of the register
  localparam int unsigned LONG_MOST = 2400000;
  localparam int unsigned REGISTER_MOST = 24'hFFFFFF;
  localparam time LONGEST_RUN = 300ms;

  typedef enum int {
      ChangedTimerState, ChangedTimerHandshake, ChangedTimerExit, ChangedTimerResetMinimum,
          ChangedTimerLinkErrorMinimum
  } changed_timer_e;

  `uvm_component_utils(timer_change_test)

  covergroup changes with function sample(changed_timer_e timer, bit is_long,
                                          bit gets_longer);
    option.per_instance = 1;
    option.comment = "timers that software changes, and how they changed";
    which: coverpoint timer;
    length: coverpoint is_long;
    way: coverpoint gets_longer;
    all: cross which, length;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    changes = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(LONGEST_RUN);
  endfunction

  virtual task run_stimulus();
    int unsigned turn = $get_initial_random_seed();
    prepare_faults();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    exchange_data();
    for (int unsigned i = 0; i < CHANGES; i++) begin
      changed_timer_e timer = changed_timer_e'(i);
      run_into(timer, (turn + i) % 2);
    end
  endtask

  // All timers except the tested one may have any value above the shortest
  local task run_into(changed_timer_e timer, bit is_long);
    int unsigned state = $urandom_range(REGISTER_MOST, SHORTEST);
    int unsigned handshake = $urandom_range(REGISTER_MOST, SHORTEST);
    int unsigned reset = $urandom_range(SHORT_MOST, SHORTEST);
    int unsigned linkerror = $urandom_range(SHORT_MOST, SHORTEST);
    int unsigned wanted = is_long ? $urandom_range(LONG_MOST, SHORT_MOST) :
                                    $urandom_range(SHORT_MOST, SHORTEST);
    int unsigned held;
    case (timer)
      ChangedTimerState: begin
        held = control_vif.state_timeout;
        state = wanted;
      end
      ChangedTimerHandshake, ChangedTimerExit: begin
        held = control_vif.handshake_timeout;
        handshake = wanted;
      end
      ChangedTimerResetMinimum: begin
        held = control_vif.reset_minimum;
        reset = wanted;
      end
      default: begin
        held = control_vif.linkerror_minimum;
        linkerror = wanted;
      end
    endcase

    // End without a response uses both timers, and the first one is short in
    // that case
    if (timer == ChangedTimerHandshake) state = $urandom_range(SHORT_MOST, SHORTEST);
    write_timers(state, handshake, reset, linkerror);
    changes.sample(timer, is_long, wanted > held);
    `uvm_info("timers_summary", $sformatf(
        "%s: state %0d, handshake %0d, RESET %0d, LinkError %0d clocks",
        timer.name(), state, handshake, reset, linkerror), UVM_LOW)
    case (timer)
      ChangedTimerState, ChangedTimerHandshake: drop_message(timer == ChangedTimerHandshake);
      ChangedTimerExit: request_exit_without_effect();
      default: end_link();
    endcase
    bring_up_link();
    exchange_data();
  endtask

  // Design waits for a message of a state, and therefore also for the
  // response to its request to end the training
  local task drop_message(bit leaves_end_unanswered);
    training_state_e state;
    int unsigned failed_before = env.training_ends.trainings_failed;
    do state = draw_state(); while (!(state inside
        {[StateMbInitParam:StateMbTrainLinkSpeed]}));
    end_link();
    failed_before = env.training_ends.trainings_failed;
    catcher.start_fault();
    spoiler.leaves_end_unanswered = leaves_end_unanswered;
    spoiler.arm(MessageFaultNeverSent, state);
    bring_up_link();
    judge_episode(env.training_ends.trainings_failed - failed_before);
    spoiler.disarm();
    spoiler.leaves_end_unanswered = 0;
  endtask

  // LinkError is caused by the timeout alone
  local task request_exit_without_effect();
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    env.remote.rdi.holds_exit_answer = 1;
    change.goal = $urandom_range(1) ? RequestDisabled : RequestLinkReset;
    fork
      change.start(env.adapter.sequencer);
    join_none
    wait (rdi_vif.pl_state_sts === StatusLinkError);
    wait (env.remote.status.state == StateReset);
    env.remote.rdi.holds_exit_answer = 0;
  endtask
endclass
