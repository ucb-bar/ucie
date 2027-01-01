// Builds the environment and reads the run's settings from the command line
class ucie_base_test extends uvm_test;
  // Above 16 GT/s the chip has to process a word every nanosecond
  localparam real FAST_CHIP_MHZ = 1250.0;
  localparam real SLOW_CHIP_MHZ = 500.0;

  // Spec's limit for the reference that both dies share, and the additional
  // deviation of each chip clock
  localparam int REF_PPM       = 300;
  localparam int CHIP_PPM      = 100;
  localparam int MAX_POSTAMBLE = 31;

  ucie_env     env;
  run_outcome  outcome;
  ucie_env_cfg cfg;
  local bit    end_is_judged;

  `uvm_component_utils(ucie_base_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    outcome = run_outcome::get();
    cfg = ucie_env_cfg::type_id::create("cfg");
    read_settings();
    build_agent_cfgs();
    choose_trainer();
    uvm_config_db#(ucie_env_cfg)::set(this, "env", "cfg", cfg);
    env = ucie_env::type_id::create("env", this);
  endfunction

  virtual function void choose_trainer();
    string trainer = "basic";
    void'($value$plusargs("TRAINER=%s", trainer));
    cfg.sweeps_each_step = trainer inside {"full", "sweep"};
    cfg.fixed_phase      = trainer == "fixed";
    ucie_trainer_seq::type_id::set_type_override(
      trainer == "full"  ? ucie_full_trainer_seq::get_type() :
      trainer == "table" ? ucie_table_trainer_seq::get_type() :
      trainer == "sweep" ? ucie_sweep_trainer_seq::get_type() :
      trainer == "bursts" ? ucie_burst_trainer_seq::get_type() :
      trainer == "wrong_valid" ? ucie_wrong_valid_trainer_seq::get_type() :
      trainer == "left_valid" ? ucie_left_valid_trainer_seq::get_type() :
      trainer == "phy_words" ? ucie_phy_words_trainer_seq::get_type() :
      trainer == "repeat" ? ucie_repeat_trainer_seq::get_type() :
      trainer == "abort" ? ucie_abort_trainer_seq::get_type() :
      trainer == "fixed" ? ucie_fixed_trainer_seq::get_type() :
                           ucie_basic_trainer_seq::get_type());
  endfunction

  local function string clock_name();
    if (cfg.clock_of(0) == cfg.clock_of(1)) return cfg.clk_mode.name();
    return {cfg.clock_of(0).name(), " and ", cfg.clock_of(1).name()};
  endfunction

  local function void read_settings();
    int    value;
    real   mhz;
    string word;
    if ($value$plusargs("RATE=%d", value)) cfg.rate = rate_of(value);
`ifdef IDEAL_PHY
    cfg.phy = "none";
`elsif ANALOG_BUMPS
    cfg.phy = "eye";
`endif
    if ($value$plusargs("CLK_MODE=%s", word))
      cfg.clk_mode = (word == "running") ? ClkModeRunning : ClkModeGated;
    if (word == "mixed") cfg.keeps_running[$urandom_range(NUM_DIES - 1)] = 1;
    if ($value$plusargs("POSTAMBLE_WORDS=%s", word) && word == "any")
      foreach (cfg.postamble_words[i]) cfg.postamble_words[i] = any_postamble();
    else if ($value$plusargs("POSTAMBLE_WORDS=%d", value))
      cfg.postamble_words = '{default: value};
    if ($value$plusargs("POSTAMBLE_WORDS_B=%d", value))
      cfg.postamble_words[1] = value;
    if ($value$plusargs("SW_REST_NS_A=%d", value)) cfg.sw_rest_ns[0] = value;
    if ($value$plusargs("SW_REST_NS_B=%d", value)) cfg.sw_rest_ns[1] = value;
    cfg.bypass_repairclk = $test$plusargs("BYPASS_REPAIRCLK");
    `uvm_info("design_build", {"RTL ", check_counts::DESIGN_ID, ", PHY ",
                               cfg.phy}, UVM_LOW)
    if ($value$plusargs("INIT_PHASE=%d", value)) cfg.init_phase_taps = value;
    if ($value$plusargs("PHASE_FROM=%d", value)) cfg.phase_from = value;
    if ($value$plusargs("PHASE_TO=%d", value)) cfg.phase_to = value;
    if ($value$plusargs("EDGE_SEL=%d", value)) cfg.clk_edge_sel = value;
    if ($value$plusargs("TABLE_EDGE_SEL=%d", value)) cfg.table_edge_sel = value;
    cfg.clock_can_move = cfg.phy != "none" || $test$plusargs("NEED_EDGE");
    if ($test$plusargs("NO_FIRST_PHASE") || !cfg.clock_can_move)
      cfg.find_first_phase = 0;
    if ($value$plusargs("START_PHASES=%d", value)) cfg.start_phases = value;
    if ($test$plusargs("NO_RESTART")) cfg.restart_dividers = 0;
    if ($value$plusargs("GATED_TESTS=%d", value)) cfg.gated_tests = value;
    if ($value$plusargs("TX_UI_DELAY=%d", value)) cfg.tx_ui_delay = value;
    if ($value$plusargs("PHASE_STEP=%d", value)) cfg.phase_step_taps = value;
    if ($value$plusargs("FINE_STEP=%d", value)) cfg.fine_step_taps = value;
    if ($value$plusargs("VREF=%d", value)) cfg.vref_code = value;
    if ($value$plusargs("VREF_STEP=%d", value)) cfg.vref_step = value;
    if ($value$plusargs("RX_DELAY_STEP=%d", value)) cfg.rx_delay_step = value;
    if ($value$plusargs("LANE_SKEW=%d", value)) cfg.lane_skew_taps = value;
    if ($value$plusargs("LINK_ERROR_CYCLES=%d", value))
      cfg.link_error_cycles = value;
    if ($value$plusargs("RESET_CYCLES=%d", value)) cfg.reset_cycles = value;
    cfg.quick_sweep = $test$plusargs("QUICK_SWEEP");
    if ($value$plusargs("TRAIN_LIMIT_US=%d", value))
      cfg.train_limit = value * 1us;
    if ($value$plusargs("RUN_LIMIT_US=%d", value)) cfg.run_limit = value * 1us;
    if ($value$plusargs("ACTIVE_US=%d", value)) cfg.active_time = value * 1us;
    if ($value$plusargs("TRAFFIC_LIMIT_US=%d", value))
      cfg.traffic_limit = value * 1us;
    cfg.asks_quadrature = $test$plusargs("ASK_QUADRATURE");
    void'($value$plusargs("PART=%s", cfg.part));
    void'($value$plusargs("BURST_KIND=%s", cfg.burst_kind));
    void'($value$plusargs("BURST_UI=%d", cfg.burst_ui));
    void'($value$plusargs("BURST_IDLE=%d", cfg.burst_idle));
    void'($value$plusargs("BURST_POSTAMBLE=%d", cfg.burst_postamble));
    void'($value$plusargs("BURST_TIMES=%d", cfg.burst_times));
    void'($value$plusargs("KNOWS_SHORT_IDLE=%d", cfg.knows_short_idle));
    void'($value$plusargs("SPOIL=%s", cfg.spoil));
    void'($value$plusargs("LOOSE_VALID=%s", cfg.loose_valid));
    void'($value$plusargs("WRONG_EVERY=%d", cfg.wrong_every));
    void'($value$plusargs("GOOD_RUN=%d", cfg.good_run));
    void'($value$plusargs("WRONG_IN=%s", cfg.wrong_in));
    void'($value$plusargs("WRONG_ON=%s", cfg.wrong_on));
    if ($value$plusargs("OUTSTANDING=%d", value)) cfg.outstanding = value;
    foreach (cfg.chip_clk_mhz[i])
      cfg.chip_clk_mhz[i] =
        rate_gts(cfg.rate) > 16 ? FAST_CHIP_MHZ : SLOW_CHIP_MHZ;
    if ($value$plusargs("CHIP_MHZ=%f", mhz))
      foreach (cfg.chip_clk_mhz[i]) cfg.chip_clk_mhz[i] = mhz;
    if ($value$plusargs("CHIP_MHZ_B=%f", mhz)) cfg.chip_clk_mhz[1] = mhz;
    draw_deviations();
    draw_gap_clock();
  endfunction

  local function void draw_gap_clock();
    string wanted;
    cfg.high_in_gaps = $urandom_range(1);
    if ($value$plusargs("GAP_CLOCK=%s", wanted)) begin
      if (!(wanted inside {"low", "turns", "extra"}))
        `uvm_fatal("gap_clock_seen", {"expected low, turns or extra, got ", wanted})
      cfg.high_in_gaps  = wanted != "low";
      cfg.extra_in_gaps = wanted == "extra";
    end
  endfunction

  // Any postamble from 16 UI up is allowed, and a value of 0 means 16. Short
  // postambles are the hardest for the receiver.
  local function int unsigned any_postamble();
    int unsigned words;
    if (!std::randomize(words) with {
          words dist {0 :/ 6, 1 :/ 2, [2:4] :/ 1, [5:MAX_POSTAMBLE] :/ 1};})
      `uvm_fatal("randomize_failed", "no postamble to draw")
    return words;
  endfunction

  // Analog run is too long for clock deviations, and its settings are
  // measured at the exact rates
  local function void draw_deviations();
    if ($test$plusargs("EXACT_CLOCKS") || cfg.phy == "eye" ||
        cfg.phy == "circuit") return;
    cfg.ref_ppm = int'($urandom_range(2 * REF_PPM)) - REF_PPM;
    foreach (cfg.chip_clk_mhz[i]) begin
      int ppm = int'($urandom_range(2 * CHIP_PPM)) - CHIP_PPM;
      cfg.chip_clk_mhz[i] *= 1.0 + (cfg.ref_ppm + ppm) / 1.0e6;
    end
  endfunction

  protected function rate_e rate_of(int gts);
    for (int rate_index = Rate4; rate_index <= Rate32; rate_index++)
      if (rate_gts(rate_e'(rate_index)) == gts) return rate_e'(rate_index);
    `uvm_fatal("rate_unknown", $sformatf("%0d GT/s is not a UCIe rate", gts))
    return Rate4;
  endfunction

  local function void build_agent_cfgs();
    if (!uvm_config_db#(virtual progress_if)::get(this, "", "progress",
                                                  cfg.progress_vif))
      `uvm_fatal("no_vif", "no progress interface")
    foreach (cfg.register_cfg[i]) begin
      string die = ucie_env_cfg::die_name(i);
      if (!uvm_config_db#(virtual clock_if)::get(this, "", {die, "_clocks"},
                                                 cfg.clock_vif[i]))
        `uvm_fatal("no_vif", {"no clock interface for ", die})
      if (!uvm_config_db#(virtual irq_if)::get(this, "", {die, "_irqs"},
                                               cfg.irq_vif[i]))
        `uvm_fatal("no_vif", {"no interrupts of ", die})
      if (!uvm_config_db#(virtual phy_words_if)::get(
            this, "", {die, "_phy_words"}, cfg.phy_words_vif[i]))
        `uvm_fatal("no_vif", {"no words of the PHY for ", die})
      if (!uvm_config_db#(virtual first_ui_if)::get(
            this, "", {die, "_first_ui"}, cfg.first_ui_vif[i]))
        `uvm_fatal("no_vif", {"no watch on the first UI for ", die})
      if (!uvm_config_db#(virtual rx_queue_if)::get(
            this, "", {die, "_rx_queue"}, cfg.rx_queue_vif[i]))
        `uvm_fatal("no_vif", {"no receive queue interface for ", die})
      if (!uvm_config_db#(virtual phy_log_if)::get(this, "", {die, "_phy_log"},
                                                   cfg.phy_log_vif[i]))
        `uvm_fatal("no_vif", {"no PHY log interface for ", die})
      cfg.register_cfg[i] = tl_cfg({die, "_reg"}, TlRoleHost, 1);
      cfg.request_cfg[i] = tl_cfg({die, "_req"}, TlRoleHost, cfg.outstanding);
      cfg.memory_cfg[i] = tl_cfg({die, "_mem"}, TlRoleDevice, 0);
      cfg.phy_port[i] = phy_port_cfg::type_id::create({die, "_phy_port_cfg"});

      // The other PHYs drive their own answers
      cfg.phy_port[i].answers = cfg.phy == "none" &&
                                !$test$plusargs("PHY_AT_ONCE");
      cfg.phy_port[i].by_request = $test$plusargs("PHY_BY_REQUEST");
      if (!uvm_config_db#(virtual phy_port_if)::get(
            this, "", {die, "_phy_port"}, cfg.phy_port[i].phy_port_vif))
        `uvm_fatal("no_vif", {"no PHY port interface for ", die})
      cfg.link_cfg[i] = link_agent_cfg::type_id::create({die, "_link_cfg"});
      cfg.link_cfg[i].from = die;
      if (!uvm_config_db#(virtual link_if)::get(this, "", {die, "_link"},
                                                cfg.link_cfg[i].link_vif))
        `uvm_fatal("no_vif", {"no link interface for ", die})
    end
  endfunction

  local function tl_agent_cfg tl_cfg(
    string name, tl_role_e role, int unsigned outstanding
  );
    tl_agent_cfg c = tl_agent_cfg::type_id::create({name, "_cfg"});
    c.role            = role;
    c.max_outstanding = outstanding;
    if (!uvm_config_db#(virtual tl_if)::get(this, "", name, c.tl_vif))
      `uvm_fatal("no_vif", {"no TileLink interface for ", name})
    return c;
  endfunction

  function void start_of_simulation_phase(uvm_phase phase);
    if ($test$plusargs("STEADY_CLOCK") && cfg.phy != "none")
      `uvm_fatal("steady_clock_phases", "expected the ideal PHY for it")
    foreach (cfg.clock_vif[i]) begin
      cfg.clock_vif[i].chip_half_ps = 0.5e6 / cfg.chip_clk_mhz[i];
      cfg.clock_vif[i].ref_ppm      = cfg.ref_ppm;
      cfg.clock_vif[i].steady       = $test$plusargs("STEADY_CLOCK");
    end
    cfg.link_cfg[0].link_vif.cut(cfg.cut_valid);
    `uvm_info("test_setup", $sformatf(
      {"PHY %s, %0d GT/s, clock %s, postamble %0d and %0d words, chip clocks ",
       "%0.3f and %0.3f MHz, reference off by %0d ppm, %0d requests waiting ",
       "at most, first phase %0d taps"},
      cfg.phy, rate_gts(cfg.rate), clock_name(), cfg.postamble_words[0],
      cfg.postamble_words[1], cfg.chip_clk_mhz[0], cfg.chip_clk_mhz[1],
      cfg.ref_ppm, cfg.outstanding, cfg.init_phase_taps), UVM_LOW)
  endfunction

  task reset_phase(uvm_phase phase);
    phase.raise_objection(this, "the clocks and dies start");
    fork
      cfg.clock_vif[0].apply_reset();
      cfg.clock_vif[1].apply_reset();
    join
    phase.drop_objection(this, "the clocks and dies start");
  endtask

  function void check_phase(uvm_phase phase);
    // Fault that is detected early ends the run before its part starts
    if (cfg.part != "" && !cfg.part_known && !outcome.ended_early())
      `uvm_fatal("part_unknown", $sformatf(
        "expected a part that this test has, none is called %s", cfg.part))
  endfunction

  // Ends the run once it has shown its fault, or once the run without the fault
  // has lasted as long. The phases before the end are skipped.
  task run_phase(uvm_phase phase);
    uvm_phase running;
    outcome.wait_for_early_end();
    running = uvm_domain::get_uvm_domain().find(uvm_main_phase::get());
    if (running.get_state() inside {UVM_PHASE_UNINITIALIZED, UVM_PHASE_DORMANT,
                                    UVM_PHASE_SCHEDULED})
      running = uvm_domain::get_uvm_domain().find(uvm_reset_phase::get());
    running.jump(uvm_post_shutdown_phase::get());
  endtask

  // Modules check here what was still pending at the end of the run. A fatal
  // error or a timeout skips the report phase, but not this.
  function void pre_abort();
    judge_open_ends();
  endfunction

  local function void judge_open_ends();
    uvm_event run_ends = uvm_event_pool::get_global("run_ends");
    if (end_is_judged) return;
    end_is_judged = 1;
    run_ends.trigger();
  endfunction

  function void report_phase(uvm_phase phase);
    bit    had_errors;
    string stops;
    judge_open_ends();
    env.m_end_checker.judge(run_outcome::errors_so_far() > 0);
    foreach (env.m_clk_checker[i]) stops = {stops, env.m_clk_checker[i].stop_text()};
    had_errors = run_outcome::errors_so_far() > 0;
    outcome.judge(stops);
    if (!had_errors) judge_own_part();
    report_rules();
  endfunction

  // Test whose own sequence evaluated no rule never reached its subject, so
  // the run is no evidence even without an error
  local function void judge_own_part();
    if (check_counts::judged_nothing(get_type_name()))
      `uvm_error("own_part_not_judged", $sformatf(
        "expected %s to check something of its own, actual nothing",
        get_type_name()))
  endfunction

  // Reports how often each rule was evaluated. An ID that ends in `_case` only
  // checks whether the test reached its intended situation, so it isn't a rule.
  local function void report_rules();
    uvm_report_server     server = uvm_report_server::get_server();
    check_counts::times_t judged = check_counts::by_rule();
    foreach (judged[rule])
      if (rule.len() > 5 && rule.substr(rule.len() - 5, rule.len() - 1) == "_case")
      begin
        if (judged[rule] > 0)
          `uvm_info("situation", $sformatf("%s %0d times", rule, judged[rule]),
                    UVM_LOW)
      end else
        `uvm_info("rule_count", $sformatf("%s evaluated %0d violated %0d", rule,
                                          judged[rule],
                                          server.get_id_count(rule)), UVM_LOW)
    if ($test$plusargs("PLACES")) check_counts::print_places();
  endfunction
endclass
