// Model of the link training. It follows the RDI state and informs the remote
// when both dies have trained
class link_training_model extends uvm_component;
  // PHY encoding of the training states
  typedef enum logic [3:0] {
    LtsmStateReset, LtsmStateSbInit, LtsmStateMbInit, LtsmStateMbTrain, LtsmStateLinkInit,
    LtsmStateActive, LtsmStatePhyRetrain, LtsmStateTrainError
  } ltsm_state_e;

  // In both cases the Adapter's clock is required for the next step
  typedef enum int {ClockCauseRdiBringUp, ClockCauseTrainingTimeout} clock_cause_e;

  virtual phy_control_if phy_control_vif;
  layer_link_status link;
  remote_phy_partner remote;
  sideband_agent sideband;
  sideband_queue_model queue;
  random_delay step_delay;

  // Delay from a cause to the training state TRAINERROR. The two dies first
  // agree on that state, and the remote may never respond
  random_delay trainerror_delay;

  // Minimum time of RDI in LinkError, in clocks
  int unsigned linkerror_minimum;

  // Time limit of the block for a response, in clocks. 0 means no limit
  int unsigned handshake_timeout;

  // Enables events that start in this PHY and not at the Adapter or the remote
  bit has_own_events = 1;

  // Percentage of trainings that fail in a run without the other events
  int unsigned failed_trainings_percent;

  local ltsm_state_e state;

  // Link goes down when a test requests it, and the remote trains it again
  // before RDI has reached the state that the Adapter waits for
  local bit remote_trains;
  local bit is_losing_link;
  local bit loses_bring_up;
  local bit loses_active;
  local bit gives_up_active;
  local state_status_e awaited_status;

  // Remaining and elapsed clocks of a failure of this PHY
  local int unsigned failure_left;
  local int unsigned failure_age;
  local bit asked_after_nop;
  local bit was_down;

  // Time after a reset in which the Adapter can request the first training.
  // After that the PHY starts it without a request
  local int unsigned first_wait;
  localparam int unsigned FIRST_WAIT_MOST = 300;
  localparam int unsigned WAITS_PERCENT = 50;

  localparam int unsigned BOTH_PINS = 3;
  localparam int unsigned EVENT_SPACING = 3000;
  localparam int unsigned RETRAIN_PERCENT = 75;
  localparam int unsigned SHORT_PERCENT = 60;
  localparam int unsigned SHORT_FAILURE = 2;

  // Block must have sampled the pin after this number of clocks
  localparam int unsigned SETTLED_CLOCKS = 4;
  localparam int unsigned TIMEOUT_PERCENT = 10;
  localparam int unsigned QUICK_PERCENT = 50;

  // Far longer than the block needs to request the Adapter's clock
  localparam int unsigned CLOCK_REQUEST_LIMIT = 1000;

  // Remote detects a lost link only in TRAINERROR and may send requests
  // until then
  bit is_loss_hidden;

  // Local error ends the next training in its first clocks. At that time the
  // Adapter still acknowledges a completed clock request, so the block can't
  // request the clock before the training has ended
  bit fails_at_once;
  bit fails_with_linkerror;
  localparam int unsigned FIRST_CLOCKS_MOST = 4;

  // Last request of the remote, a few clocks before RESET stops the
  // sideband
  sideband_msg_e last_words = SidebandMsgUndefined;
  localparam int unsigned LAST_CLOCKS_MOST = 12;

  // Next link is lost during the RDI bring-up, with this as the last
  // request of the remote
  sideband_msg_e bring_up_ends_with = SidebandMsgUndefined;

  // RESET follows two clocks after the first event and one clock after the
  // second, unless RDI still delays it
  event ends_trainerror;
  event leaves_trainerror;

  // Bring-ups end in a timeout a few clocks after RDI reached Active
  bit times_out_in_active;
  localparam int unsigned ACTIVE_CLOCKS_MOST = 12;

  // Injected faults that break the required order of the training
  local bit skips_state;
  local bit trains_on;
  local bit stays_in_reset;
  local bit hides_bring_up;
  local bit opens_dead_link;
  local bit leaves_linkerror;

  `uvm_component_utils(link_training_model)

  covergroup clock_causes with function sample(
      clock_cause_e reason, bit is_running);
    option.per_instance = 1;
    option.comment = "the PHY's own reasons to request the clock";
    cause: coverpoint reason;
    clock_was_running: coverpoint is_running;
  endgroup

  covergroup first_trainings with function sample(bit by_request,
                                                  bit is_requested);
    option.per_instance = 1;
    option.comment = "RDI-COM-02, what starts the first training after a reset";
    starts: coverpoint by_request;
    asked: coverpoint is_requested;
    each: cross starts, asked {
      ignore_bins no_request = binsof(starts) intersect {1} &&
                               binsof(asked) intersect {0};
    }
  endgroup

  covergroup training_states with function sample(
      ltsm_state_e from, ltsm_state_e to);
    option.per_instance = 1;
    option.comment = "the training states the block was shown";
    change: coverpoint {from, to} {
      bins error_while_training = {{LtsmStateMbTrain, LtsmStateTrainError}};
      bins error_from_reset = {{LtsmStateReset, LtsmStateTrainError}};
      bins error_from_active = {{LtsmStateActive, LtsmStateTrainError}};
      bins error_in_bring_up = {{LtsmStateLinkInit, LtsmStateTrainError}};
      bins retrain = {{LtsmStateActive, LtsmStatePhyRetrain}};
      bins trained = {{LtsmStateMbTrain, LtsmStateLinkInit}};
    }
  endgroup

  // Set by a test while the remote still sends a message of the previous link.
  // No such message may arrive once the next training has started
  bit waits_for_old_word;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    clock_causes = new();
    training_states = new();
    first_trainings = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    step_delay = random_delay::type_id::create("step_delay");
    step_delay.set_range(1, 40);
    trainerror_delay = random_delay::type_id::create("trainerror_delay");
    trainerror_delay.set_range(1, HANDSHAKE_TIMEOUT);
    trainerror_delay.vary(0);
    if (!uvm_config_db #(virtual phy_control_if)::get(this, "", "vif", phy_control_vif))
      `uvm_fatal("no_interface", "no phy_control_if named vif")
    skips_state = is_injected("skips_training_state");
    trains_on = is_injected("trains_on_in_link_error");
    stays_in_reset = is_injected("stays_in_reset");
    hides_bring_up = is_injected("hides_bring_up");
    opens_dead_link = is_injected("opens_dead_link");
    leaves_linkerror = is_injected("leaves_train_error_soon");
  endfunction

  local function bit is_injected(string fault);
    return $test$plusargs({"error=", fault}) && !$test$plusargs("no_fault");
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      fork begin
        start_over();
        link.wait_for_reset_exit();

        // Each of the two pins alone must be sufficient for the next reset
        phy_control_vif.driver_cb.reset_pins <= $urandom_range(BOTH_PINS, 1);
        fork
          train();
          count_reset();
          watch_requests();
          follow_failure();
          if (has_own_events) make_own_events();
          if (has_own_events) wait_with_config_traffic();
        join_none
        wait (link.in_reset);
        disable fork;
      end join
    end
  endtask

  // Domain Reset also resets the training
  local function void start_over();
    asked_after_nop = 0;
    was_down = 0;
    first_wait = happens(WAITS_PERCENT) ? $urandom_range(FIRST_WAIT_MOST) : 0;
    remote_trains = 0;
    is_losing_link = 0;
    gives_up_active = 0;
    failure_left = 0;
    failure_age = 0;
    show_state(LtsmStateReset);
    stop_sideband();
    phy_control_vif.driver_cb.internal_link_error <= 0;
    phy_control_vif.driver_cb.internal_retrain_request <= 0;
    phy_control_vif.driver_cb.internal_reset <= 0;
    phy_control_vif.driver_cb.config_traffic_waiting <= 0;
    phy_control_vif.driver_cb.training_timeout <= 0;
    phy_control_vif.driver_cb.linkerror_minimum <= linkerror_minimum;
    phy_control_vif.driver_cb.handshake_timeout <= handshake_timeout;
  endfunction

  // Software writes the registers and soon restores the old values. The first
  // clock has the same reason as in `ask_for_retrain`
  task lengthen_timers(int unsigned handshake, int unsigned linkerror,
                       int unsigned clocks);
    @(phy_control_vif.driver_cb);
    if (handshake_timeout != 0) phy_control_vif.driver_cb.handshake_timeout <= handshake;
    phy_control_vif.driver_cb.linkerror_minimum <= linkerror;
    repeat (clocks) @(phy_control_vif.driver_cb);
    phy_control_vif.driver_cb.handshake_timeout <= handshake_timeout;
    phy_control_vif.driver_cb.linkerror_minimum <= linkerror_minimum;
  endtask

  // Before the training there is no sideband, and an error leaves its state
  // unchanged
  local function void show_state(ltsm_state_e next);
    loses_bring_up = 0;
    loses_active = 0;
    if (next == LtsmStateSbInit) queue.set_frozen(0);
    if (next == LtsmStateReset) phy_control_vif.driver_cb.sideband_is_down <= 1;
    else if (next != LtsmStateTrainError) phy_control_vif.driver_cb.sideband_is_down <= 0;
    phy_control_vif.driver_cb.is_bringing_up_rdi <= next == LtsmStateLinkInit &&
                                        !hides_bring_up;
    training_states.sample(state, next);
    `uvm_info("training", next.name(), UVM_HIGH)
    state = next;
    phy_control_vif.driver_cb.ltsm_state <= next;
    phy_control_vif.driver_cb.is_recentering <= is_training(next);
  endfunction

  local function bit is_training(ltsm_state_e state);
    return state inside {LtsmStateSbInit, LtsmStateMbInit, LtsmStateMbTrain,
                         LtsmStatePhyRetrain};
  endfunction

  // Spec requires the block to request the Adapter's clock, but doesn't
  // require the PHY to wait for the acknowledge. The PHY may finish the
  // training before it arrives
  local task confirm_recentering();
    if (happens(QUICK_PERCENT)) return;
    while (is_training(state) && permits_clock_gating(link.status) &&
           phy_control_vif.driver_cb.clock_granted !== 1) @(phy_control_vif.driver_cb);
  endtask

  // Training uses the same wires, so the remote has received our response
  // to its Retrain before both dies can complete the training
  local task finish_training(bit from_retrain = 0);
    while (from_retrain && queue.holds(SidebandMsgLinkMgmtRdiRspRetrain) &&
           !is_link_down(link.status)) @(phy_control_vif.driver_cb);
    repeat (step_delay.draw()) @(phy_control_vif.driver_cb);
    while (!remote.is_ready_to_train() && !is_link_down(link.status))
      @(phy_control_vif.driver_cb);
    confirm_recentering();

    // Training can't succeed once RDI has left the link
    if (has_left_link() || link.status == StatusLinkError ||
        from_retrain && is_link_down(link.status)) begin
      take_link_down();
      return;
    end
    show_state(LtsmStateLinkInit);
    expect_clock_request(ClockCauseRdiBringUp);
    remote.finish_training();
  endtask

  // Training samples the state directly, one clock before the monitors
  // report it
  local function bit is_rdi_in(state_status_e status);
    return phy_control_vif.driver_cb.rdi_status === status;
  endfunction

  local function bit has_left_link();
    return is_rdi_in(StatusLinkReset) || is_rdi_in(StatusDisabled) ||
           is_rdi_in(StatusLinkError);
  endfunction

  // Minimum time for which software keeps the PHY in RESET. Most tests use a
  // shorter time, as the block doesn't count it
  int unsigned reset_least;
  local int unsigned clocks_in_reset;

  local task count_reset();
    forever begin
      @(phy_control_vif.driver_cb);
      clocks_in_reset = state == LtsmStateReset ? clocks_in_reset + 1 : 0;
    end
  endtask

  // LinkError may move RESET to TRAINERROR first
  local task wait_in_reset();
    repeat (step_delay.draw()) begin
      if (is_rdi_in(StatusLinkError)) return;
      @(phy_control_vif.driver_cb);
    end
    while (clocks_in_reset < reset_least && !is_rdi_in(StatusLinkError))
      @(phy_control_vif.driver_cb);
  endtask

  // With RDI in LinkError the training keeps its state until TRAINERROR
  local task go_to(ltsm_state_e next);
    repeat (step_delay.draw()) @(phy_control_vif.driver_cb);
    if (skips_state && next == LtsmStateMbInit) next = LtsmStateMbTrain;
    if (!is_rdi_in(StatusLinkError) || trains_on) show_state(next);
  endtask

  // `pl_clk_req` can't rise again while the old acknowledge is still high
  local task expect_clock_request(clock_cause_e cause);
    clock_causes.sample(cause, phy_control_vif.driver_cb.clock_requested === 1);
    fork
      begin
        int unsigned clocks;
        do begin
          @(phy_control_vif.driver_cb);
          if (phy_control_vif.driver_cb.clock_acknowledged !== 1) clocks++;
        end while (phy_control_vif.driver_cb.clock_requested !== 1 &&
                   clocks < CLOCK_REQUEST_LIMIT);
        if (phy_control_vif.driver_cb.clock_requested !== 1)
          `uvm_error("clock_request", $sformatf(
              "expected pl_clk_req within %0d clocks of %s, actual none",
              CLOCK_REQUEST_LIMIT, cause.name()))
      end
    join_none
  endtask

  local task train();
    forever begin
      // Wait in RESET may have ended for this reason in the same clock
      if (state != LtsmStateReset || !is_rdi_in(StatusLinkError))
        @(phy_control_vif.driver_cb);
      if (state == LtsmStateReset && is_rdi_in(StatusLinkError)) begin
        if (stays_in_reset) @(phy_control_vif.driver_cb);
        visit_trainerror();
        continue;
      end

      // RDI still moves down for the remote's request on the old link
      if (state == LtsmStateReset && (phy_control_vif.driver_cb.down_move_pending === 1 ||
                                  waits_for_old_word)) continue;
      case (state)
        LtsmStateReset:
          if (link.status == StatusReset &&
              (was_down ? asked_after_nop : may_begin()))
            initialize_link();
          else if (remote_trains) follow_remote();
          else if (link.status inside {StatusLinkReset, StatusDisabled} &&
                   link.request == RequestActive) leave_link_down();
        LtsmStateLinkInit:
          if (link.status == StatusActive && times_out_in_active) begin
            repeat ($urandom_range(ACTIVE_CLOCKS_MOST)) @(phy_control_vif.driver_cb);
            time_out();
          end else if (link.status == StatusActive) show_state(LtsmStateActive);
          else if (is_lost() || loses_bring_up) take_link_down();
        LtsmStateActive:
          if (link.status == StatusRetrain) retrain();
          else if (loses_active ||
                   (remote_trains ? is_losing_link : is_lost()))
            take_link_down();
        default: ;
      endcase
    end
  endtask

  // "RDI status is Reset and there is a NOP to Active transition on the state
  // request" is one of the triggers. The PHY's own triggers are others
  local function bit may_begin();
    bit is_on_request = first_wait != 0 && asked_after_nop;
    if (first_wait != 0) first_wait--;
    if (first_wait != 0 && !is_on_request) return 0;
    first_wait = 0;
    first_trainings.sample(is_on_request, link.request == RequestActive);
    `uvm_info("first_training", is_on_request ? "by the Adapter's request"
                                              : "without a request", UVM_LOW)
    return 1;
  endfunction

  local function bit is_lost();
    return is_link_down(link.status) &&
           (link.status != StatusReset || state == LtsmStateActive);
  endfunction

  // RESET holds as long as RDI is in LinkError, even if LinkError starts only
  // at this point
  local task initialize_link();
    wait_in_reset();
    if (link.status != StatusReset || !is_rdi_in(StatusReset)) return;
    if (reset_least != 0) situation_log::note("reset_for_full_time");
    if (fails_at_once) begin
      fail_at_once();
      return;
    end
    show_state(LtsmStateSbInit);
    go_to(LtsmStateMbInit);
    remote.restart();
    sideband.restart_link();

    // The two dies have to exchange their parameters
    #MESSAGE_TIME @(phy_control_vif.driver_cb);
    go_to(LtsmStateMbTrain);
    if (link.status == StatusLinkError || has_left_link()) take_link_down();
    else if (bring_up_ends_with != SidebandMsgUndefined) lose_bring_up();
    else if (!training_fails()) finish_training();
    else if ($urandom_range(1)) time_out();
    else time_out_harmlessly();
  endtask

  local task fail_at_once();
    bit was_asked = 0;
    phy_control_vif.driver_cb.config_traffic_waiting <= 1;
    while (phy_control_vif.driver_cb.clock_granted !== 1) @(phy_control_vif.driver_cb);
    phy_control_vif.driver_cb.config_traffic_waiting <= 0;
    while (phy_control_vif.driver_cb.clock_requested === 1) @(phy_control_vif.driver_cb);
    show_state(LtsmStateSbInit);
    repeat ($urandom_range(FIRST_CLOCKS_MOST, 1)) begin
      @(phy_control_vif.driver_cb);
      was_asked |= phy_control_vif.driver_cb.clock_requested === 1;
    end
    if (!was_asked) situation_log::note("training_over_before_clock_request");
    if (fails_with_linkerror) report_failure();
    take_link_down();

    // RDI stays in Reset and the training restarts without a request
    if (!fails_with_linkerror) was_down = 0;
    fails_at_once = 0;
  endtask

  local task lose_bring_up();
    @(phy_control_vif.driver_cb);
    show_state(LtsmStateLinkInit);
    expect_clock_request(ClockCauseRdiBringUp);
    last_words = bring_up_ends_with;
    bring_up_ends_with = SidebandMsgUndefined;
    repeat (step_delay.draw()) @(phy_control_vif.driver_cb);
    take_link_down();
  endtask

  function void expect_loss(state_status_e awaited_status);
    phy_control_vif.leaves_link_up = 1;
    this.awaited_status = awaited_status;
    remote_trains = 1;
  endfunction

  // Loses the link without a last request of the remote, and only while RDI
  // isn't up
  function void lose_bring_up_now();
    if (state == LtsmStateLinkInit) loses_bring_up = 1;
  endfunction

  // Remote's PHY has failed while RDI may still be up
  function void lose_active_now();
    if (state == LtsmStateActive) loses_active = 1;
  endfunction

  function void lose_link();
    is_losing_link = 1;
  endfunction

  function bit is_up_for_remote();
    return remote_trains && !is_losing_link && state == LtsmStateMbTrain;
  endfunction

  // RESET may last a single clock. The training waits for RDI and ends once RDI
  // has followed the Adapter
  local task follow_remote();
    if ($urandom_range(1)) wait_in_reset();
    if (is_rdi_in(StatusLinkError)) return;
    is_losing_link = 0;
    show_state(LtsmStateSbInit);
    remote.forget_requests();
    remote.restart();
    sideband.restart_link();
    go_to(LtsmStateMbInit);
    go_to(LtsmStateMbTrain);
    while (link.status != awaited_status) @(phy_control_vif.driver_cb);
    remote_trains = 0;
    take_link_down();
  endtask

  local task retrain();
    remote.link_lost();
    go_to(LtsmStatePhyRetrain);
    go_to(LtsmStateMbTrain);
    while (remote_trains && !is_losing_link) @(phy_control_vif.driver_cb);
    if (is_link_down(link.status) || is_losing_link) take_link_down();
    else if (training_fails()) time_out();
    else finish_training(1);
  endtask

  local function bit training_fails();
    return happens(has_own_events ? TIMEOUT_PERCENT : failed_trainings_percent);
  endfunction

  local task report_timeout();
    phy_control_vif.driver_cb.training_timeout <= 1;
    expect_clock_request(ClockCauseTrainingTimeout);
    @(phy_control_vif.driver_cb);
    phy_control_vif.driver_cb.training_timeout <= 0;
  endtask

  // Masked timeout leaves RDI in Reset and the training restarts
  local task time_out_harmlessly();
    report_timeout();
    take_link_down();
    was_down = 0;
  endtask

  // The PHY reports the timeout as fatal one clock after the timeout report
  local task time_out();
    report_timeout();
    report_failure();
    take_link_down();
  endtask

  // Sideband carries nothing from RESET until its initialization has ended
  local function void stop_sideband();
    remote.restart();
    sideband.stop_link();
  endfunction

  local task take_link_down();
    if (opens_dead_link && is_training(state) && has_left_link()) begin
      show_state(LtsmStateLinkInit);
      @(phy_control_vif.driver_cb);
    end
    if (!is_loss_hidden) remote.link_lost();
    visit_trainerror();
    remote.link_lost();
    stop_sideband();
    was_down = 1;
  endtask

  // "it is required for Physical Layer to be in TRAINERROR as long as RDI is in
  // LinkError"
  local task visit_trainerror();
    bit was_link_down = sideband.driver.is_link_down;
    if (has_sideband(state)) repeat (trainerror_delay.draw()) @(phy_control_vif.driver_cb);
    else if (state != LtsmStateReset && !fails_at_once)
      repeat (step_delay.draw()) @(phy_control_vif.driver_cb);
    if (state != LtsmStateReset && !fails_at_once) confirm_recentering();
    show_state(LtsmStateTrainError);
    forever begin
      leave_no_link_up();

      // Response to these requests is sent or not
      if ($urandom_range(1)) bring_last_words();

      // RESET follows only after every packet has been sent
      queue.set_frozen(1);
      bring_last_words();

      // Packet accepted when the freeze began is inside one clock later
      do begin
        @(phy_control_vif.driver_cb);
        -> ends_trainerror;
        @(phy_control_vif.driver_cb);
      end while (!queue.is_empty());

      // No message of the remote may arrive in the clock in which its path is
      // removed
      sideband.driver.is_link_down = 1;
      -> leaves_trainerror;
      @(phy_control_vif.driver_cb);

      // Last packet may have brought RDI up or moved it to LinkError
      if (link.status != StatusLinkError && !is_rdi_in(StatusLinkError) &&
          !is_up_for_nothing()) break;
      sideband.driver.is_link_down = was_link_down;
      queue.set_frozen(0);
    end
    show_state(LtsmStateReset);
  endtask

  // RDI may show LinkError one clock after a failure led to TRAINERROR
  local task leave_no_link_up();
    do begin
      if (is_up_for_nothing()) give_up_active();
      while (link.status == StatusLinkError) begin
        if (leaves_linkerror) leave_too_soon();
        @(phy_control_vif.driver_cb);
      end
      repeat (step_delay.draw()) @(phy_control_vif.driver_cb);
    end while (link.status == StatusLinkError || is_up_for_nothing());
  endtask

  // Leaves the state once per run and returns in the next clock
  local task leave_too_soon();
    if (!is_rdi_in(StatusLinkError)) return;
    leaves_linkerror = 0;

    // TRAINERROR must first be visible on the pins
    @(phy_control_vif.driver_cb);
    show_state(LtsmStateReset);
    @(phy_control_vif.driver_cb);
    show_state(LtsmStateTrainError);
  endtask

  // With the exit agreed, RDI only waits for the end of its stall
  local function bit is_up_for_nothing();
    return !is_link_down(link.status) && !remote_trains;
  endfunction

  // Active responses may still bring RDI up while the training is lost. A
  // PHY that drops such a link requests LinkError
  local task give_up_active();
    gives_up_active = 1;
    phy_control_vif.driver_cb.internal_link_error <= 1;
    while (!is_link_down(link.status)) @(phy_control_vif.driver_cb);
    gives_up_active = 0;
  endtask

  local task bring_last_words();
    if (last_words == SidebandMsgUndefined) return;
    remote.bring(last_words);
    last_words = SidebandMsgUndefined;
    repeat ($urandom_range(LAST_CLOCKS_MOST)) @(phy_control_vif.driver_cb);
  endtask

  local function bit has_sideband(ltsm_state_e state);
    return !(state inside {LtsmStateReset, LtsmStateSbInit});
  endfunction

  // Block leaves these states when the PHY reports completion
  local task leave_link_down();
    wait_in_reset();
    if (is_rdi_in(StatusLinkError)) return;
    phy_control_vif.driver_cb.internal_reset <= 1;
    @(phy_control_vif.driver_cb);
    phy_control_vif.driver_cb.internal_reset <= 0;
    while (link.status != StatusReset && !is_rdi_in(StatusLinkError))
      @(phy_control_vif.driver_cb);
  endtask

  // Sideband works at this point and the training continues for some time
  task wait_for_training();
    wait (state inside {LtsmStateMbInit, LtsmStateMbTrain});
  endtask

  function bit is_sideband_up();
    return has_sideband(state) && state != LtsmStateTrainError;
  endfunction

  // Both dies request Active next
  task wait_for_bring_up();
    wait (state == LtsmStateLinkInit);
  endtask

  // PHY can't clear its error earlier
  task wait_for_trainerror();
    while (link.status == StatusLinkError &&
           (state != LtsmStateTrainError || failure_left != 0)) @(phy_control_vif.driver_cb);
  endtask

  // Software may have cleared the error that caused LinkError, and then no
  // request of the Adapter is needed. The PHY holds the pin until RDI has left
  // LinkError, as the exit first waits for the Adapter's clock and an open
  // stall
  task end_linkerror();
    phy_control_vif.driver_cb.internal_reset <= 1;
    while (link.status == StatusLinkError) @(phy_control_vif.driver_cb);
    phy_control_vif.driver_cb.internal_reset <= 0;
  endtask

  // After the link went down, only a change from NOP to Active starts the
  // training again
  local task watch_requests();
    bit nop_seen;
    forever begin
      @(phy_control_vif.driver_cb);
      if (link.status != StatusReset) begin
        nop_seen = 0;
        asked_after_nop = 0;
      end else if (link.request == RequestNop) nop_seen = 1;
      else if (link.request == RequestActive && nop_seen) asked_after_nop = 1;
    end
  endtask

  local task make_own_events();
    forever begin
      repeat ($urandom_range(EVENT_SPACING)) @(phy_control_vif.driver_cb);
      if (link.status != StatusActive) continue;
      if (happens(RETRAIN_PERCENT)) ask_for_retrain();
      else report_failure();
    end
  endtask

  // Test calls this at any time. Without the first clock both values could be
  // written at one edge, and the block would never sample the request
  task ask_for_retrain();
    `uvm_info("training", "requests Retrain", UVM_HIGH)
    @(phy_control_vif.driver_cb);
    phy_control_vif.driver_cb.internal_retrain_request <= 1;
    @(phy_control_vif.driver_cb);
    phy_control_vif.driver_cb.internal_retrain_request <= 0;
  endtask

  task report_failure();
    `uvm_info("training", "reports a failure", UVM_HIGH)
    failure_left = SHORT_FAILURE;
    if (has_own_events && !happens(SHORT_PERCENT))
      failure_left = $urandom_range(2 * linkerror_minimum, SHORT_FAILURE);
    phy_control_vif.driver_cb.internal_link_error <= 1;
    @(phy_control_vif.driver_cb);
  endtask

  // RDI may leave LinkError if "no internal condition such as an error state
  // requires the lower layer to remain in LinkError"
  local task follow_failure();
    logic [3:0] status_before;
    forever begin
      @(phy_control_vif.driver_cb);
      if (failure_left > 0) failure_age++;
      else failure_age = 0;
      if (failure_age > SETTLED_CLOCKS && link.status != StatusLinkError &&
          status_before == StatusLinkError)
        `uvm_error("LayerLinkErrorHeldWhileRequested", $sformatf(
            "expected LinkError while the PHY fails, actual %s",
            status_name(link.status)))
      status_before = link.status;
      if (failure_left > 0) failure_left--;
      if (failure_left == 0 && !gives_up_active)
        phy_control_vif.driver_cb.internal_link_error <= 0;
    end
  endtask

  // With packets for the Adapter, RDI has already requested its clock
  function void hold_clock(bit is_held);
    phy_control_vif.driver_cb.config_traffic_waiting <= is_held;
  endfunction

  // Packets for the Adapter need its clock in every link state
  local task wait_with_config_traffic();
    forever begin
      repeat ($urandom_range(EVENT_SPACING)) @(phy_control_vif.driver_cb);
      phy_control_vif.driver_cb.config_traffic_waiting <= 1;
      repeat (step_delay.draw()) @(phy_control_vif.driver_cb);
      phy_control_vif.driver_cb.config_traffic_waiting <= 0;
    end
  endtask
endclass
