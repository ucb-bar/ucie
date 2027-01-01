// Drives the static pins of a run, starts the clocks and runs the stimulus
virtual class logical_phy_base_test extends agent_base_test;
  logical_phy_config cfg;
  logical_phy_env env;

  // All credits have to be returned after an interval without packets, and the
  // check waits for that
  localparam realtime QUIET_TIME = 6us;

  virtual testbench_clock_if testbench_clock_vif;
  virtual control_if control_vif;
  virtual phy_port_if phy_port_vif;
  protected virtual rdi_if rdi_vif;

  // On the chip Start is a register bit. A write sets it, and it stays set
  // until the training that it started is in ACTIVE or TRAINERROR. A request
  // for a down state or a Domain Reset clears it as well. Every fourth seed
  // drives a pulse instead. Close to RDI's Reset or to a Domain Reset Start
  // doesn't fall, because on the chip only a request for a down state could
  // cause that, and no training is then required
  localparam int unsigned SEEDS_PER_PULSE = 4;
  localparam int unsigned FALLS_AFTER = 4;
  localparam logic [3:0] LINK_IN_RESET = 0;
  localparam logic [3:0] LINK_IN_SBINIT = 1;
  localparam logic [3:0] LINK_IN_LINKINIT = 4;
  localparam logic [3:0] LINK_IN_ACTIVE = 5;
  localparam logic [3:0] LINK_IN_TRAINERROR = 7;
  local int unsigned clocks_since_reset;
  local bit may_start_fall;

  // 1 if a fault was detected, which ends the run
  local bit is_cut_short;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual testbench_clock_if)::get(
            this, "", "clocks", testbench_clock_vif) ||
        !uvm_config_db #(virtual control_if)::get(
            this, "", "control", control_vif) ||
        !uvm_config_db #(virtual phy_port_if)::get(
            this, "", "phy_pins", phy_port_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "an interface of the testbench is missing")
    cfg = logical_phy_config::type_id::create("cfg");
    if (!cfg.randomize()) `uvm_fatal("randomize_failed", "cfg")
    cfg.phy_port.phy_port_vif = phy_port_vif;
    adjust_config();
    choose_clock();
    slow_down_phy();
    control_vif.words_sent_most = 4'(cfg.phy.words_sent_most);
    control_vif.words_held_most = 4'(cfg.phy.words_held_most);
    `uvm_info("test_config", cfg.sprint(), UVM_LOW)
    env = logical_phy_env::type_id::create("env", this);
    env.cfg = cfg;
  endfunction

  // The only injected fault in the PHY and not in the design. Its mainband path
  // takes longer than a whole sideband message
  local function void slow_down_phy();
    localparam int unsigned UI_TOO_MANY = 384;
    if (injected_fault::name() != "phy_too_slow") return;
    cfg.phy.transmit_delay_words = UI_TOO_MANY / WORD_UI;
    `uvm_info("fault_injected", "phy_too_slow struck", UVM_LOW)
  endfunction

  // Each test runs in each clock mode, regardless of its own selection. Both
  // dies request a free-running clock, neither does, or one of the two
  local function void choose_clock();
    string mode;
    bit design_has_free_clock = ^$get_initial_random_seed();
    if (!$value$plusargs("forwarded_clock=%s", mode)) return;
    if (!(mode inside {"gated", "free_running", "mixed"}))
      `uvm_fatal("clock_settings", $sformatf(
          "expected gated, free_running or mixed, actual %s", mode))
    cfg.requests_running_clock =
        mode == "free_running" || mode == "mixed" && design_has_free_clock ||
        needs_free_clock();
    cfg.remote.requests_running_clock =
        mode == "free_running" || mode == "mixed" && !design_has_free_clock ||
        needs_free_clock();
  endfunction

  protected virtual function bit needs_free_clock();
    return 0;
  endfunction

  // Injected fault reports the time at which it takes effect
  protected virtual function bit was_injected();
    uvm_report_server server = uvm_report_server::get_server();
    return server.get_id_count("fault_injected") != 0;
  endfunction

  protected virtual function void note_early_end();
    is_cut_short = 1;
    if (catcher != null) catcher.is_over = 1;
  endfunction

  // Tests restrict the settings of the run here
  protected virtual function void adjust_config();
  endfunction

  // Seed selects the termination, and half of any consecutive seeds have it
  protected function void draw_termination();
    localparam int unsigned SEEDS_ALIKE = 2;
    int unsigned seed = $get_initial_random_seed();
    cfg.is_remote_terminated = seed / SEEDS_ALIKE % 2;
  endfunction

  // Number of errors that software allows per Lane, which is 0 in every third
  // seed. The threshold for all Lanes together has no register
  protected function void draw_threshold();
    localparam int unsigned THRESHOLDS = 3;
    localparam int unsigned THRESHOLD_MOST = 64;
    int unsigned seed = $get_initial_random_seed();
    cfg.lane_error_threshold =
        seed % THRESHOLDS == 0 ? 0 : 16'(seed * 37 % THRESHOLD_MOST + 1);
    cfg.test_setup.is_aggregate = 0;
    cfg.test_setup.error_threshold = cfg.lane_error_threshold;
  endfunction

  virtual task run_phase(uvm_phase phase);
    uvm_objection objection = phase.get_objection();
    set_pins();
    objection.set_drain_time(this, QUIET_TIME);
    objection.raise_objection(this, "test sequence");
    fork
      follow_start();
    join_none
    super.run_phase(phase);
    if (is_cut_short) objection.set_drain_time(this, 0);
    else end_unbroken();
    objection.drop_objection(this, "test sequence");
  endtask

  // Run that broke the link or may have a failed training ends with a
  // training that must not fail
  protected virtual task end_unbroken();
  endtask

  local function void set_pins();
    control_vif.local_parameters = cfg.local_parameters();
    control_vif.is_remote_terminated = cfg.is_remote_terminated;
    control_vif.target_width = cfg.target_width;
    control_vif.masked_lanes = cfg.masked_lanes;
    control_vif.skips_clock_check = cfg.skips_clock_check;
    control_vif.requests_equalizer = cfg.requests_equalizer;
    control_vif.is_receiver_terminated = cfg.is_receiver_terminated;
    control_vif.state_timeout = cfg.has_timers_off ? 0 : cfg.state_timeout;
    control_vif.handshake_timeout = control_vif.state_timeout;
    control_vif.reset_minimum = cfg.reset_minimum();
    control_vif.linkerror_minimum = cfg.linkerror_minimum();
    control_vif.overrides_tests = cfg.overrides_tests;
    control_vif.setup_sends_lane_id = cfg.test_setup.kind == PatternKindLaneId;
    control_vif.setup_is_burst_mode = cfg.test_setup.is_burst_mode;
    control_vif.setup_burst_ui = cfg.test_setup.burst_ui;
    control_vif.setup_idle_ui = cfg.test_setup.idle_ui;
    control_vif.setup_iterations = cfg.test_setup.iterations;
    control_vif.setup_error_threshold = cfg.test_setup.error_threshold;
    control_vif.setup_is_aggregate = cfg.test_setup.is_aggregate;
    control_vif.lane_error_threshold = cfg.lane_error_threshold;
  endfunction

  protected task start_training();
    @(control_vif.cb);
    write_start();
    @(control_vif.cb);
    if ($get_initial_random_seed() % SEEDS_PER_PULSE == 0) drop_start();
  endtask

  // While a link that is down is in training "this bit's transition from 0 to 1
  // is ignored", so the pin never rises there
  protected function void write_start();
    if (!is_link_in_training()) control_vif.cb.starts_training <= 1;
    else `uvm_info("start_ignored", $sformatf("in state %0d",
                   control_vif.cb.link_state), UVM_LOW)
  endfunction

  protected function bit is_link_in_training();
    return control_vif.cb.link_state inside {[LINK_IN_SBINIT:LINK_IN_LINKINIT]} &&
           rdi_vif.pl_state_sts inside {StatusReset, StatusLinkReset,
                                         StatusDisabled, StatusLinkError};
  endfunction

  protected task drop_start();
    while (!may_start_fall) @(control_vif.cb);
    control_vif.cb.starts_training <= 0;
  endtask

  local task follow_start();
    logic [3:0] last_link_state = LINK_IN_RESET;
    bit was_link_down_requested;
    bit has_to_fall;
    bit has_begun_training;
    bit was_up;
    bit was_in_training;
    forever begin
      bit requests_link_down;
      bit is_new_state;
      @(control_vif.cb);
      is_new_state = control_vif.cb.link_state !== last_link_state;
      if (control_vif.cb.starts_training === 1 && !was_up && was_in_training)
        `uvm_error("start_in_training", $sformatf(
            "expected no Start of the testbench in a training, actual one in %0d",
            last_link_state))
      was_up = control_vif.cb.starts_training === 1;
      was_in_training = is_link_in_training();
      requests_link_down = rdi_vif.lp_linkerror === 1 ||
          rdi_vif.lp_state_req inside {RequestLinkReset, RequestDisabled};
      follow_reset(requests_link_down);
      if (is_new_state && control_vif.cb.link_state === LINK_IN_SBINIT)
        has_begun_training = control_vif.cb.starts_training === 1;
      if (control_vif.cb.starts_training !== 1) begin
        has_to_fall = 0;
        has_begun_training = 0;
      end else if (control_vif.cb.reset !== 0 ||
                   has_begun_training && is_new_state &&
                   control_vif.cb.link_state inside {LINK_IN_ACTIVE,
                                                 LINK_IN_TRAINERROR})
        control_vif.cb.starts_training <= 0;
      else has_to_fall |= requests_link_down && !was_link_down_requested;
      if (has_to_fall && may_start_fall) control_vif.cb.starts_training <= 0;
      was_link_down_requested = requests_link_down;
      last_link_state = control_vif.cb.link_state;
    end
  endtask

  // RDI can return to Reset at the next edge if the local Adapter requests it
  local function void follow_reset(bit requests_link_down);
    bit is_down = rdi_vif.pl_state_sts inside {StatusLinkReset,
                                                StatusDisabled,
                                                StatusLinkError};
    if (control_vif.cb.reset !== 0 || rdi_vif.pl_state_sts !== StatusReset)
      clocks_since_reset = 0;
    else if (clocks_since_reset <= FALLS_AFTER) clocks_since_reset++;
    may_start_fall = control_vif.cb.reset === 0 &&
        (rdi_vif.pl_state_sts === StatusReset ?
             clocks_since_reset > FALLS_AFTER :
             !(is_down && rdi_vif.lp_state_req === RequestActive));
  endfunction

  // Software writes its timers with the link up. The remote uses the longer of
  // the two limits
  protected task write_timers(int unsigned state, int unsigned handshake,
                          int unsigned reset, int unsigned linkerror);
    int unsigned longest = state > handshake ? state : handshake;
    @(control_vif.cb);
    control_vif.state_timeout = state;
    control_vif.handshake_timeout = handshake;
    control_vif.reset_minimum = reset;
    control_vif.linkerror_minimum = linkerror;
    env.set_time_limits(state, handshake, reset, linkerror);
    env.remote.set_time_limits(longest * logical_phy_config::CLOCK_PERIOD,
                               env.remote.residency_minimum);
  endtask

  virtual function void report_phase(uvm_phase phase);
    string excuses[$];
    super.report_phase(phase);
    expected_fault_catcher::list_uses(excuses);
    foreach (excuses[i]) `uvm_info("exemptions_used", excuses[i], UVM_LOW)
  endfunction
endclass
