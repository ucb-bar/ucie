// Local software makes a Lane stuck in the next Retrain, to show that the
// link can operate without it. The register selects the logical Lane, so with
// reversed packages another pin has the fault. A request that isn't started, or
// that selects another module or an unused Lane, has no effect
class injected_fault_test extends software_repair_test;
  localparam int unsigned LINKS = 4;
  localparam time LONGEST_RUN = 9ms;

  // Seed selects the module and the package orientation, and each link of a
  // run uses another Lane, so that 16 consecutive seeds cover all of them
  localparam int unsigned MODULES = 2;
  local int unsigned lane_without_way_out;
  localparam int unsigned ORDERS = 2;

  // Number of bursts of a pattern that distinguish a stuck Lane from a toggling
  // one
  localparam int unsigned BURSTS_TO_JUDGE = 64;
  localparam realtime LONGEST_RETRAIN = 1ms;
  localparam int unsigned CLOCKS_TO_CLEAR = 4;

  typedef enum int {InjectionNotStarted, InjectionOnOtherModule, InjectionOnIdleLane,
      InjectionActive} injection_state_e;

  // State of the register when a link comes up
  typedef enum int {InitialInjectionNone, InitialInjectionFromPreviousLink,
      InitialInjectionBeforeLinkUp} initial_injection_e;
  localparam int unsigned FIRST_REQUESTS = 3;

  // Cause of the end of a Retrain before LINKSPEED can clear Busy. The last two
  // occur while the test of LINKSPEED runs, with the timeout directly before
  // the last response of the test arrives
  typedef enum int {RetrainBreakLocalTimeout, RetrainBreakRemote, RetrainBreakAdapter,
      RetrainBreakDuringTest,
                RetrainBreakTimeoutNearTestEnd} retrain_break_e;
  localparam int unsigned TEST_NS_MOST = 400;
  localparam int unsigned CLOCKS_LEFT_MOST = 80;
  localparam logic [4:0] LINKSPEED_STEP = 5'h13;

  `uvm_component_utils(injected_fault_test)

  covergroup injections with function sample(injection_state_e request,
                                             retrain_encoding_e need,
                                             int unsigned lane, bit is_x8,
                                             bit is_reversed);
    option.per_instance = 1;
    option.comment = "Runtime Link Test Control, a Lane stuck on purpose";
    kind: coverpoint request;
    named: coverpoint lane {bins lanes[] = {[0:15]};}
    narrows: coverpoint lane iff (need == RetrainEncodingRepair) {
      bins lanes[] = {[0:15]};
    }
    no_way_out: coverpoint lane iff (need == RetrainEncodingSpeedIdle) {
      bins lanes[] = {[0:15]};
    }
    width: coverpoint is_x8;
    order: coverpoint is_reversed;
    kind_and_link: cross kind, width, order;
    narrows_in: cross narrows, width, order {
      ignore_bins no_lane = binsof(width) intersect {1} &&
                            binsof(narrows) intersect {[8:15]};
    }
  endgroup

  covergroup breaks with function sample(retrain_break_e cause, bit has_new_start);
    option.per_instance = 1;
    option.comment = "Runtime Link Test Control, Start after a broken Retrain";
    ended_by: coverpoint cause;
    new_start: coverpoint has_new_start;
    both: cross ended_by, new_start;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    injections = new();
    breaks = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.is_x8 = $get_initial_random_seed() % MODULES;
    cfg.remote.is_x8 = 0;

    // Causes the design to time out first
    cfg.remote.extra_residency_percent = remote_choices::EXTRA_RESIDENCY_MOST;

    // Link whose width can't be reduced requires a lower rate
    if (cfg.maximum_rate == DataRate4Gt) cfg.maximum_rate = DataRate8Gt;
    if (cfg.remote.maximum_rate == DataRate4Gt)
      cfg.remote.maximum_rate = DataRate8Gt;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(LONGEST_RUN);
  endfunction

  virtual task run_stimulus();
    int unsigned seed = $get_initial_random_seed();
    int unsigned first = seed / (MODULES * ORDERS) * LINKS;

    // Upper Lanes exist only in a module with sixteen Lanes
    lane_without_way_out = seed / MODULES * LINKS % DATA_LANES;
    env.to_remote.faults.is_reversed = seed / MODULES % ORDERS;
    env.from_remote.faults.is_reversed = $urandom_range(1);
    env.to_remote.faults.module_lanes = is_x8() ? HALF_LANES : DATA_LANES;
    env.from_remote.faults.module_lanes = is_x8() ? HALF_LANES : DATA_LANES;
    testbench_clock_vif.apply_reset();
    fork
      begin
        fork
          clear_busy();
        join_none
        break_links(first);
        disable fork;
      end
    join
  endtask

  local task break_links(int unsigned first);
    for (int unsigned link = 0; link < LINKS; link++) begin
      if (link > 0) end_stale_link();
      try_link((first + link) % DATA_LANES,
               initial_injection_e'(link % FIRST_REQUESTS));
    end
    end_stale_link();
    raise_link();
    for (retrain_break_e cause = cause.first(); ; cause = cause.next()) begin
      start_after_break(cause, 1);
      start_after_break(cause, 0);
      if (cause == cause.last()) break;
    end
  endtask

  local task raise_link();
    start_training();
    bring_up_link();
    predict_link();
    check_link();
  endtask

  // Software may write a new Start once Busy is cleared, which may happen while
  // the design is still in TRAINERROR. The old Retrain must not clear it again.
  // Without a new one the next Retrain repairs nothing
  local task start_after_break(retrain_break_e cause, bit has_new_start);
    int unsigned usual_limit = control_vif.state_timeout;
    `uvm_info("retrain_interrupted", $sformatf("%s, new Start 0b%0b", cause.name(),
                                          has_new_start), UVM_LOW)
    breaks.sample(cause, has_new_start);
    env.training_ends.may_fail_trainings = 1;
    write_request(lane_in_use(), InjectionActive);
    break_retrain(cause);

    // As early as software may write it
    for (int unsigned i = 0; i < CLOCKS_TO_CLEAR &&
         control_vif.is_runtime_test_busy !== 0; ) begin
      @(control_vif.cb);
      if (control_vif.link_state === TRAINERROR_CODE) i++;
    end
    if (control_vif.is_runtime_test_busy !== 0)
      `uvm_error("repair_completed", "expected Busy cleared, actual 1")
    if (has_new_start) write_request(lane_in_use(), InjectionActive);
    wait (env.remote.status.state == StateReset);
    if (cause == RetrainBreakTimeoutNearTestEnd) set_state_limit(usual_limit);
    env.remote.messages.spoiler.disarm();
    env.training_ends.may_fail_trainings = 0;
    raise_link();
    retrain_with_request_of_before(has_new_start);
    end_stale_link();
    raise_link();
  endtask

  local task break_retrain(retrain_break_e cause);
    message_spoiler spoiler = env.remote.messages.spoiler;
    case (cause)
      RetrainBreakLocalTimeout: spoiler.aim(MessageFaultNeverSent, StateMbTrainRxClkCal,
                               SidebandMsgMbTrainRxClkCalStartReq);
      RetrainBreakRemote: spoiler.arm(MessageFaultTrainingEnded, StateMbTrainRxClkCal);
      default: ;
    endcase
    request_local_retrain();
    if (cause == RetrainBreakTimeoutNearTestEnd) begin
      run_out_of_time();
      return;
    end
    if (cause == RetrainBreakAdapter)
      wait (env.remote.status.state == StateMbTrainRxClkCal);
    else if (cause == RetrainBreakDuringTest) begin
      wait (env.remote.status.state == StateMbTrainLinkSpeed);
      wait (requests.has_test_open);
      #($urandom_range(TEST_NS_MOST) * 1ns);
      if (!requests.has_test_open)
        `uvm_error("end_during_test", "expected a test in progress, actual none")
    end else return;
    take_link_down();
  endtask

  // Software may write its timers at any time, and here only a few cycles of
  // the state remain then
  local task run_out_of_time();
    int unsigned clocks_taken;
    while (control_vif.cb.training_step !== LINKSPEED_STEP ||
           control_vif.cb.link_state === PHYRETRAIN_CODE) @(control_vif.cb);
    while (!requests.waits_for_test_end) begin
      @(control_vif.cb);
      if (control_vif.cb.training_step === LINKSPEED_STEP) clocks_taken++;
      else clocks_taken = 0;
    end
    set_state_limit(clocks_taken + $urandom_range(CLOCKS_LEFT_MOST, 1));
  endtask

  local task set_state_limit(int unsigned limit);
    write_timers(limit, control_vif.handshake_timeout, control_vif.reset_minimum,
                 control_vif.linkerror_minimum);
  endtask

  // Local Adapter ends the link, which isn't a failure of the PHY
  local task end_stale_link();
    env.training_ends.may_fail_trainings = 1;
    end_link();
    env.training_ends.may_fail_trainings = 0;
  endtask

  // Register keeps a completed request, also one whose link failed. The
  // first training of a link isn't a Retrain, so a request that software starts
  // without a link waits
  local task try_link(int unsigned lane, initial_injection_e first);
    if (first == InitialInjectionNone) write_request(lane, InjectionNotStarted);
    if (first == InitialInjectionBeforeLinkUp) begin
      // Request of the old link ends when RESET is visible, so software
      // writes later
      wait (control_vif.link_state === RESET_CODE);
      repeat (CLOCKS_TO_CLEAR) @(control_vif.cb);
      write_request(lane, InjectionActive);
    end
    env.moving_lanes.start_over();
    start_training();
    bring_up_link();
    predict_link();
    judge_lanes('0);
    check_link();
    if (first != InitialInjectionNone) begin
      retrain_with_request_of_before(first == InitialInjectionBeforeLinkUp);
      end_stale_link();
      try_link(lane, InitialInjectionNone);
      return;
    end
    inject($urandom_range(1) ? InjectionNotStarted : InjectionOnOtherModule, lane);
    if (need_for(lane) == RetrainEncodingRepair) inject(InjectionActive, lane);
    else begin
      // Upper Lanes of a module that has eight
      inject(InjectionOnIdleLane, lane);
      inject(InjectionActive, lane - HALF_LANES);
    end
    inject(InjectionNotStarted, lane_in_use());
    inject(InjectionOnIdleLane, lane_not_in_use());
    inject_with_no_way_out(is_in_use(lane_without_way_out) ?
                           lane_without_way_out : lane_in_use());
    lane_without_way_out = (lane_without_way_out + 1) % DATA_LANES;
  endtask

  // Attempt of the old link ended with that link
  local task retrain_with_request_of_before(bit is_early);
    int unsigned lane = control_vif.repair_lane;
    retrain_encoding_e wanted = is_early ? need_for(lane) :
                                           RetrainEncodingTxSelfCal;
    `uvm_info("req_from_previous_state", $sformatf(
        "Lane %0d, started while the link was down %0d, Busy %0d", lane,
        is_early, control_vif.is_runtime_test_busy), UVM_LOW)
    if (control_vif.is_runtime_test_busy !== is_early)
      `uvm_error("repair_completed", $sformatf(
          "expected Busy %0d with the link up, actual %0d", is_early,
          control_vif.is_runtime_test_busy))
    note(!is_early ? InjectionNotStarted :
         wanted == RetrainEncodingTxSelfCal ? InjectionOnIdleLane : InjectionActive, lane, wanted);
    retrain();
    judge_request(wanted, lane);
    if (wanted == RetrainEncodingRepair)
      expected_width = settle_width(expected_width.transmit, without(lane),
                                    full_map(), FOLLOWS_IN_THE_END);
    check_link();
    exchange_data();
  endtask

  local function bit is_in_use(int unsigned lane);
    lane_set_t in_use = lanes_of(expected_width.receive);
    return in_use[lane];
  endfunction

  local function int unsigned lane_in_use();
    int unsigned lane;
    lane_set_t in_use = lanes_of(expected_width.receive);
    do lane = $urandom_range(DATA_LANES - 1); while (!in_use[lane]);
    return lane;
  endfunction

  local function int unsigned lane_not_in_use();
    int unsigned lane;
    lane_set_t in_use = lanes_of(expected_width.receive);
    if (in_use == '1) `uvm_fatal("no_unused_lane", "all Lanes are in use")
    do lane = $urandom_range(DATA_LANES - 1); while (in_use[lane]);
    return lane;
  endfunction

  local task write_request(int unsigned lane, injection_state_e request);
    @(control_vif.cb);
    control_vif.cb.repair_lane <= lane;
    control_vif.cb.injects_fault <= 1;
    control_vif.cb.requests_repair <= request != InjectionOnOtherModule;
    if (request == InjectionNotStarted) control_vif.cb.is_runtime_test_busy <= 0;
    else start_busy();
  endtask

  // Fault may disable only the half with that Lane, and no other Lane may
  // stop in the patterns of the training
  local task inject(injection_state_e request, int unsigned lane);
    retrain_encoding_e wanted = request == InjectionActive ? need_for(lane) :
                                                    RetrainEncodingTxSelfCal;
    note(request, lane, wanted);
    write_request(lane, request);
    env.moving_lanes.start_over();
    retrain();
    judge_request(wanted, lane);
    if (control_vif.is_runtime_test_busy !== 0)
      `uvm_error("repair_completed", "expected Busy cleared, actual 1")
    if (wanted == RetrainEncodingRepair)
      expected_width = settle_width(expected_width.transmit, without(lane),
                                    full_map(), FOLLOWS_IN_THE_END);
    judge_lanes('0);
    check_link();
    exchange_data();
  endtask

  // Only the rate can still be reduced, and the Lane is stuck at the next rate
  // as well. The spec doesn't state whether the fault continues after the first
  // lower rate. If it does, the link tries all rates and then fails
  local task inject_with_no_way_out(int unsigned lane);
    lane_set_t stuck = '0;
    stuck[lane] = 1;
    note(InjectionActive, lane, RetrainEncodingSpeedIdle);
    env.patterns.injected_lanes = stuck;
    env.held_lanes.injected_lanes = stuck;
    env.training_ends.may_fail_trainings = 1;
    write_request(lane, InjectionActive);
    env.moving_lanes.start_over();
    request_local_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    leave_linkspeed();
    judge_request(RetrainEncodingSpeedIdle, lane);
    judge_lanes(stuck);
    await_end(env.remote.status.rate);
    env.patterns.injected_lanes = '0;
    env.held_lanes.injected_lanes = '0;
  endtask

  // Returns at the end of the first test or at the end of the training,
  // whichever is first
  local task leave_linkspeed();
    fork
      begin
        fork
          wait (env.remote.status.state inside {StateTrainError, StateReset});
          begin
            wait (env.remote.status.state == StateMbTrainLinkSpeed);
            wait (env.remote.status.state != StateMbTrainLinkSpeed);
          end
          #(LONGEST_RETRAIN);
        join_any
        disable fork;
      end
    join
  endtask

  local task await_end(data_rate_e tested_at);
    bit comes_up;
    data_rate_e lowest = tested_at;
    fork
      begin
        fork
          forever begin
            wait (env.remote.status.state == StateMbTrainLinkSpeed);
            lowest = env.remote.status.rate;
            wait (env.remote.status.state != StateMbTrainLinkSpeed);
          end
          begin
            wait (env.remote.status.state inside {StateActive, StateTrainError,
                                                  StateReset});
            comes_up = env.remote.status.state == StateActive;
          end
          #(LONGEST_RETRAIN);
        join_any
        disable fork;
      end
    join
    `uvm_info("state_without_exit", $sformatf(
        "%s, tested at %s at first and %s in the end, Busy %0d",
        comes_up ? "the link is up" : "the link failed", tested_at.name(),
        lowest.name(), control_vif.is_runtime_test_busy), UVM_LOW)
    if (!comes_up && lowest != DataRate4Gt)
      `uvm_error("rates_tested", $sformatf(
          "expected a test at 4 GT/s before the link fails, lowest was %s",
          lowest.name()))
    if (!comes_up) return;
    bring_up_link();
    exchange_data();
  endtask

  local function void note(injection_state_e request, int unsigned lane,
                           retrain_encoding_e need);
    injections.sample(request, need, lane, is_x8(),
                      env.to_remote.faults.is_reversed);
    `uvm_info("injected_fault", $sformatf(
        "%s, Lane %0d of %s, needs %s, reversed %0d", request.name(), lane,
        expected_width.receive.name(), need.name(),
        env.to_remote.faults.is_reversed), UVM_LOW)
  endfunction

  local function void judge_request(retrain_encoding_e wanted,
                                    int unsigned lane);
    if (requests.local_request != wanted)
      `uvm_error("repair_as_requested", $sformatf(
          "expected %s for Lane %0d, actual %s", wanted.name(), lane,
          requests.local_request.name()))
  endfunction

  local function void judge_lanes(lane_set_t wanted);
    lane_set_t still =
        env.moving_lanes.still_among(lanes_of(expected_width.receive));
    if (env.moving_lanes.bursts < BURSTS_TO_JUDGE)
      `uvm_error("patterns_seen_summary", $sformatf(
          "expected at least %0d bursts in the Retrain, actual %0d",
          BURSTS_TO_JUDGE, env.moving_lanes.bursts))
    else if (still != wanted)
      `uvm_error("stuck_lane_as_requested", $sformatf(
          "expected Lanes %04h stuck in the Retrain, actual %04h", wanted,
          still))
  endfunction
endclass
