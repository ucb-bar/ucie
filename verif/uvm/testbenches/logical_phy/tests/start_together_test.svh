// Triggers of a training from Reset without a previous link, also directly
// after a Domain Reset. "RDI status is Reset and there is a NOP to Active
// transition on the state request" is sufficient. Software's Start and the
// remote's pattern may occur at the same time, which still results in one
// training. The local Adapter may also withdraw its request during it. The
// training then continues, and RDI stays in Reset until the Adapter sends the
// request again
class start_together_test extends link_up_test;
  localparam int unsigned EPISODES = 8;
  localparam int unsigned CLOCKS_MOST = 3;
  localparam int unsigned PATTERN_NS_MOST = 700;
  localparam int unsigned REST_NS_MOST = 4000;

  // Measured from the request or the end of the minimum time in RESET,
  // whichever is later. The spec has no value
  localparam realtime LONGEST_START = 1us;

  localparam logic [3:0] RESET_CODE = 0;

  typedef enum int {StartSourcesAdapterOnly, StartSourcesAdapterAndSoftware,
      StartSourcesAdapterAndRemote, StartSourcesAll} start_sources_e;
  typedef enum int {StartOrderBefore, StartOrderSameClock, StartOrderAfter,
      StartOrderNone} start_order_e;

  local eager_adapter_driver driver;
  local realtime reset_since;
  local realtime request_time;
  local realtime started_at;

  `uvm_component_utils(start_together_test)

  covergroup starts with function sample(start_sources_e start, start_order_e order,
                                         bit has_reset, bit is_taken_back,
                                         training_state_e state);
    option.per_instance = 1;
    option.comment = "what starts a training from Reset, and when";
    requester_side: coverpoint start;
    software_against_adapter: coverpoint order;
    behind_reset: coverpoint has_reset;
    taken_back: coverpoint is_taken_back;
    taken_back_in: coverpoint state iff (is_taken_back) {
      bins states[] = {[StateSbInit:StateMbTrainLinkSpeed]};
    }
    all: cross requester_side, behind_reset, taken_back;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    starts = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        eager_adapter_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
  endfunction

  // Remote starts a training only in selected episodes
  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.starts_training = 0;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
    driver.requests_before_training = 1;
  endfunction

  virtual task run_stimulus();
    int unsigned seed = $get_initial_random_seed();
    fork
      watch_pins();
    join_none
    testbench_clock_vif.apply_reset();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      bit has_reset = i == 0 || $urandom_range(1);
      if (i > 0) go_to_reset(has_reset);
      run_episode(start_sources_e'((seed + i) % 4), has_reset, $urandom_range(1));
      exchange_data();
    end
  endtask

  // Local Adapter causes this end, and no later training may fail
  local task go_to_reset(bit has_reset);
    env.training_ends.may_fail_trainings = 1;
    end_link();
    if (has_reset) testbench_clock_vif.apply_reset();
    else leave_to_reset();
    env.training_ends.may_fail_trainings = 0;
  endtask

  local task run_episode(start_sources_e start, bit has_reset, bit takes_back);
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    training_state_e state = training_state_e'(
        $urandom_range(32'(StateMbTrainLinkSpeed), 32'(StateSbInit)));
    int unsigned ended_before = env.training_ends.links_ended;
    start_order_e order;
    request_time = 0;
    started_at = 0;
    active.goal = RequestActive;

    // Half of them occur after the minimum residency of RESET
    if ($urandom_range(1))
      #(cfg.reset_minimum() * logical_phy_config::CLOCK_PERIOD * 2);
    `uvm_info("link_error_episode", $sformatf("%s%s%s", start.name(),
        has_reset ? " after a reset" : "",
        takes_back ? {", taken back in ", state.name()} : ""), UVM_LOW)
    if (start inside {StartSourcesAdapterAndRemote, StartSourcesAll}) begin
      cfg.remote.starts_training = 1;
      #($urandom_range(PATTERN_NS_MOST) * 1ns);
    end
    fork
      active.start(env.adapter.sequencer);
      if (start inside {StartSourcesAdapterAndSoftware, StartSourcesAll}) start_beside_adapter();
    join_none
    judge_start();
    cfg.remote.starts_training = 0;
    if (takes_back) begin
      // SBINIT may have ended when the check of the start completes
      wait (env.remote.status.state inside {[state:StateMbTrainLinkSpeed]});
      state = env.remote.status.state;
      take_back();
    end
    wait (env.remote.status.state == StateLinkInit);
    if (takes_back) judge_rest();
    starts.sample(start, order_of_starts(), has_reset, takes_back, state);
    order = order_of_starts();
    if ((order == StartOrderNone) != (start inside {StartSourcesAdapterOnly,
        StartSourcesAdapterAndRemote}))
      `uvm_error("software_started", $sformatf(
          "expected a start of software as in %s, actual %s", start.name(),
          order.name()))
    `uvm_info("training_started", $sformatf("%s, software %s", start.name(),
                                   order.name()), UVM_LOW)
    bring_up_link();
    if (env.training_ends.links_ended != ended_before)
      `uvm_error("one_training", $sformatf(
          "expected the link up in one training, actual %0d ended",
          env.training_ends.links_ended - ended_before))
  endtask

  local task start_beside_adapter();
    bit comes_first = $urandom_range(3) == 0;
    if (comes_first) @(control_vif.cb);
    else begin
      @(driver.asks);
      repeat ($urandom_range(1) ? 0 : $urandom_range(CLOCKS_MOST))
        @(control_vif.cb);
    end
    write_start();

    // Register ignores a write during the training
    if (is_link_in_training() && started_at == 0) started_at = $realtime;
  endtask

  local task watch_pins();
    logic [3:0] request = RequestNop;
    logic was_started = 0;
    logic [3:0] state = RESET_CODE;
    forever begin
      logic [3:0] now;
      @(control_vif.cb);
      now = rdi_vif.monitor_cb.pins.lp_state_req;
      if (now === RequestActive && request === RequestNop && request_time == 0)
        request_time = $realtime;
      if (control_vif.cb.starts_training === 1 && was_started === 0)
        started_at = $realtime;
      if (control_vif.cb.link_state === RESET_CODE &&
          (state !== RESET_CODE || control_vif.cb.reset !== 0))
        reset_since = $realtime;
      request = now;
      was_started = control_vif.cb.starts_training;
      state = control_vif.cb.link_state;
    end
  endtask

  // First trigger starts it. If only the Adapter has a trigger, no other
  // one may start the training
  local task judge_start();
    realtime earliest;
    wait (request_time != 0 || started_at != 0);

    // RESET may begin in this cycle, and is visible one cycle later
    repeat (2) @(negedge control_vif.clock);
    earliest = reset_since +
               cfg.reset_minimum() * logical_phy_config::CLOCK_PERIOD;
    if (earliest < $realtime) earliest = $realtime;
    #(earliest + LONGEST_START - $realtime);
    if (control_vif.link_state === RESET_CODE)
      `uvm_error("req_starts_training", $sformatf(
          "expected a training %0t after the request at %0t, actual none",
          LONGEST_START, request_time))
    wait (control_vif.link_state !== RESET_CODE);
  endtask

  local function start_order_e order_of_starts();
    if (started_at == 0) return StartOrderNone;
    if (started_at == request_time) return StartOrderSameClock;
    return started_at < request_time || request_time == 0 ? StartOrderBefore : StartOrderAfter;
  endfunction

  local task take_back();
    rdi_state_sequence rest = rdi_state_sequence::type_id::create("rest");
    rest.goal = RequestNop;
    rest.takes_back = 1;
    rest.start(env.adapter.sequencer);
  endtask

  // No side has requested Active yet, so RDI has to stay in Reset
  local task judge_rest();
    #($urandom_range(REST_NS_MOST) * 1ns);
    if (rdi_vif.pl_state_sts !== StatusReset)
      `uvm_error("reset_until_requested", $sformatf(
          "expected Reset without a request, actual %0h",
          rdi_vif.pl_state_sts))
  endtask
endclass
