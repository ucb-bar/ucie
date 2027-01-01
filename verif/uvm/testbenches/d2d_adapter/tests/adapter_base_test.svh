// Base class with the environment and the settings that all tests share. Each
// test selects a sequence
virtual class adapter_base_test extends agent_base_test;
  adapter_env env;
  adapter_env_config cfg;
  virtual clock_reset_if clock_reset_vif;

  // In clocks of the design
  protected int unsigned timeout_cycles;

  // PHY's receive clock stops from time to time
  local bit parks_receive_clock;
  local receive_clock_driver receive_clock;

  localparam realtime CLOCK_PERIOD = 1ns;
  localparam int unsigned ALWAYS_ON_PERCENT = 12;
  localparam int unsigned SLOW_ANSWER_SHARE = 4;
  localparam int unsigned QUICK_ANSWER = 8;
  localparam int unsigned LONG_TIMEOUT_FACTOR = 2;
  localparam int unsigned EARLY_TRAINING_PERCENT = 40;
  localparam int unsigned EXIT_AFTER_TRAINING_PERCENT = 75;
  localparam int unsigned HALF_THE_TIME = 50;
  localparam int unsigned RELEASE_GAP_MOST = 60;
  localparam int unsigned FRAMING_ERROR_MOST = 20;
  localparam int unsigned FRAMING_ERROR_TO_END_PERCENT = 40;
  localparam int unsigned SLOWEST_PERCENT = 10;
  localparam int unsigned SLOW_PERCENT = 25;
  localparam int unsigned PARKS_PERCENT = 50;
  localparam int unsigned SLOW_TIMEOUT_FACTOR = 64;

  // Receiver only closes after its clock ran, or had no edge for about 100
  // clocks. A clock that returns for less time than the receiver needs restarts
  // that count
  localparam int unsigned PARKED_CLOCKS = 400;
  localparam int unsigned TRAINING_LEAST = 1024;
  localparam int unsigned TRAINING_MOST = 2000;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual clock_reset_if)::get(
            this, "", "clock_reset_vif", clock_reset_vif))
      `uvm_fatal("no_interface", "no clock_reset_if named clock_reset_vif")
    cfg = adapter_env_config::type_id::create("cfg");
    cfg.clock_reset_vif = clock_reset_vif;
    configure();
    if (parks_receive_clock) begin
      receive_clock = receive_clock_driver::type_id::create("receive_clock",
                                                            this);
      receive_clock.clock_reset_vif = clock_reset_vif;
    end
    if (parks_transmit_clock()) begin
      phy_transmit_clock_driver transmit_clock =
          phy_transmit_clock_driver::type_id::create("transmit_clock", this);
      transmit_clock.clock_reset_vif = clock_reset_vif;
    end
    env = adapter_env::type_id::create("env", this);
    env.cfg = cfg;
  endfunction

  // Our own PHY pauses it for a change of rate or phase
  local function bit parks_transmit_clock();
    return parks_receive_clock && cfg.m_fdi_agent_cfg.has_separate_clocks &&
           ($test$plusargs("parks_transmit_clock") || happens(PARKS_PERCENT));
  endfunction

  // Driver stops the clock once, and then lets it run only for a word
  protected function void leave_clock_to_sequence();
    if (receive_clock == null)
      `uvm_fatal("forwarded_clock", "this test needs a clock that stops")
    receive_clock.runs_for_words_only = 1;
  endfunction

  local function bit chooses_gated_clock();
    string mode;
    if (!$value$plusargs("forwarded_clock=%s", mode))
      return may_park_clock() && happens(PARKS_PERCENT);
    if (!(mode inside {"gated", "free_running"}) ||
        mode == "gated" && !may_park_clock())
      `uvm_fatal("forwarded_clock", {"not for this test: ", mode})
    return mode == "gated";
  endfunction

  protected virtual function bit may_park_clock();
    return 1;
  endfunction

  protected virtual function void configure();
    adapter_design_s built;
    bit is_slow = happens(slow_percent());
    int unsigned longest_answer;
    if (!uvm_config_db #(adapter_design_s)::get(this, "", "design", built))
      `uvm_fatal("no_design", "no adapter_design_s named design")
    longest_answer = built.timeout;
    cfg.clock_period = CLOCK_PERIOD;
    cfg.has_report_pins = built.has_report_pins;
    cfg.plays_registers = built.plays_registers;
    cfg.first_block_base = built.first_block_base;
    cfg.m_fdi_agent_cfg.has_separate_clocks = has_separate_clocks(built);
    cfg.m_rdi_agent_cfg.has_separate_clocks = cfg.m_fdi_agent_cfg.has_separate_clocks;
    parks_receive_clock = cfg.m_rdi_agent_cfg.has_separate_clocks && chooses_gated_clock();
    cfg.m_fdi_agent_cfg.has_retimer_pins = built.has_retimer_pins;
    cfg.m_rdi_agent_cfg.has_retimer_pins = built.has_retimer_pins;
    cfg.set_config_credits(built.config_credits);
    cfg.parks_receive_clock = parks_receive_clock;
    if (cfg.m_rdi_agent_cfg.has_separate_clocks) separate_data_clocks();

    // Spec's timeouts are far longer than any delay of a layer, but those
    // of the build are short. A run with a slow layer therefore needs longer
    // ones
    if (is_slow) longest_answer *= SLOW_TIMEOUT_FACTOR;
    timeout_cycles = choose_timeout(longest_answer);
    if (parks_receive_clock && timeout_cycles != 0)
      timeout_cycles += PARKED_CLOCKS;
    cfg.set_timeouts(timeout_cycles);
    cfg.answer_limit = longest_answer * CLOCK_PERIOD;
    cfg.pm_watch_time = built.pm_watch * CLOCK_PERIOD;
    cfg.pm_answer_limit = built.pm_answer * CLOCK_PERIOD;
    cfg.m_fdi_agent_cfg.linkerror_residency = built.linkerror;
    cfg.m_rdi_agent_cfg.linkerror_residency = built.linkerror;
    set_training_delay(cfg.m_rdi_agent_cfg.training_delay);
    cfg.m_fdi_agent_cfg.vary_habits(is_slow);
    cfg.m_rdi_agent_cfg.vary_habits(is_slow);

    // Spec doesn't require an Adapter to give pl_trdy to a Protocol Layer
    // that shows no lp_irdy. With separate clocks the Protocol Layer may
    // therefore not wait for it
    if (cfg.m_fdi_agent_cfg.has_separate_clocks) cfg.m_fdi_agent_cfg.irdy_after_stall_percent = 0;
    cfg.m_fdi_agent_cfg.holds_clock_request = happens(ALWAYS_ON_PERCENT);
    cfg.m_rdi_agent_cfg.holds_clock_request = happens(ALWAYS_ON_PERCENT);
    if (has_broken_requests()) cfg.allow_broken_requests();

    // Receiver ignores them
    cfg.m_fdi_agent_cfg.sends_reserved_bits = happens(HALF_THE_TIME);
    cfg.m_rdi_agent_cfg.sends_reserved_bits = cfg.m_fdi_agent_cfg.sends_reserved_bits;

    // Spec doesn't define what happens to a message without a link
    cfg.m_rdi_agent_cfg.drops_old_messages = !has_late_messages();

    // Harder than a real link. A PHY may only train again from Reset, and the
    // Adapter has to tolerate more than that
    cfg.m_rdi_agent_cfg.early_training_percent = EARLY_TRAINING_PERCENT;
    cfg.m_rdi_agent_cfg.late_presence_percent = HALF_THE_TIME;
    cfg.m_rdi_agent_cfg.may_stall_in_linkerror = 1;
    cfg.m_rdi_agent_cfg.stall_in_linkerror_percent = HALF_THE_TIME;
    cfg.m_fdi_agent_cfg.holds_word_percent = HALF_THE_TIME;
    cfg.m_rdi_agent_cfg.sends_in_stall = happens(HALF_THE_TIME);
    cfg.m_rdi_agent_cfg.framing_error_most = FRAMING_ERROR_MOST;
    cfg.m_rdi_agent_cfg.framing_error_to_end_percent = FRAMING_ERROR_TO_END_PERCENT;
    cfg.m_rdi_agent_cfg.exit_after_training_percent = EXIT_AFTER_TRAINING_PERCENT;
    cfg.m_remote_agent_cfg.delay_unit = CLOCK_PERIOD;
    cfg.m_remote_agent_cfg.response_limit = cfg.handshake_timeout;

    // With a slow remote the design is always first. Even a slow one answers
    // well before the design times out
    cfg.m_remote_agent_cfg.response_delay.set_range(
        0, $urandom_range(1) ? longest_answer / SLOW_ANSWER_SHARE
                             : QUICK_ANSWER);
    cfg.m_remote_agent_cfg.ready_percent = $urandom_range(100, SLOWEST_PERCENT);

    // Spec gives the refusal of a power management state an earliest and a
    // latest time
    cfg.m_remote_agent_cfg.pm_response_delay.set_range(built.pm_watch,
                                           built.pm_answer - 1);
  endfunction

  // PHY ends its stalls early and a LinkReset on its own, and the remote
  // may end a link that has just trained
  protected function void allow_close_stalls();
    cfg.m_rdi_agent_cfg.linkreset_ends_itself_percent = HALF_THE_TIME;
    cfg.m_rdi_agent_cfg.early_release_percent = HALF_THE_TIME;
    cfg.m_rdi_agent_cfg.early_release_gap.set_range(0, RELEASE_GAP_MOST);
    cfg.m_rdi_agent_cfg.may_pass_active = 1;
  endfunction

  // "Physical Layer must remain in RESET for a minimum of 4 ms", so the Adapter
  // has left the old link long before the new one shows
  protected virtual function void set_training_delay(random_delay delay);
    delay.set_range(TRAINING_LEAST, TRAINING_MOST);
  endfunction

  // Every test runs with every rate, unless its case needs a certain one
  local function void separate_data_clocks();
    cfg.data_clocks.clock_period = cfg.clock_period;
    draw_data_clocks(cfg.data_clocks);

    // Drawn in each case, so that the rest of a run doesn't depend on it
    void'($value$plusargs("late_percent=%d", cfg.data_clocks.late_percent));
    crossing_skew_pkg::late_percent = cfg.data_clocks.late_percent;
    clock_reset_vif.separate_clocks(cfg.data_clocks.transmit_period / 2,
                                    cfg.data_clocks.receive_period / 2);
    cfg.linkerror_follow_clocks = adapter_env_config::follow_clocks(
        cfg.data_clocks.transmit_period, cfg.clock_period);
    cfg.receive_trip_clocks = adapter_env_config::trip_clocks(
        cfg.data_clocks.receive_period, cfg.clock_period);
    if (cfg.data_clocks.late_percent != 0)
      cfg.late_edge_clocks = adapter_env_config::missed_edge_clocks(
          cfg.data_clocks.receive_period, cfg.clock_period);
    `uvm_info("data_clocks", cfg.data_clocks.convert2string(), UVM_LOW)
  endfunction

  protected virtual function void draw_data_clocks(data_clock_plan clocks);
    clocks.draw();
  endfunction

  protected virtual function bit has_separate_clocks(adapter_design_s built);
    return built.has_data_clocks;
  endfunction

  // Software sets it, and a build only has a default that keeps runs short
  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    randcase
      2: return by_default;
      1: return $urandom_range(by_default, by_default * LONG_TIMEOUT_FACTOR);
      1: return may_wait_for_ever() ? 0 : by_default;
    endcase
  endfunction

  // None for a test that waits for many timeouts
  protected virtual function int unsigned slow_percent();
    return SLOW_PERCENT;
  endfunction

  // Only for tests in which every message gets its answer
  protected virtual function bit may_wait_for_ever();
    return 0;
  endfunction

  protected virtual function void note_early_end();
    cfg.was_cut_short = 1;
    cfg.m_remote_agent_cfg.was_cut_short = 1;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    adapter_capabilities_s offer = raw_streaming_capabilities();
    super.connect_phase(phase);
    if ($urandom_range(1)) offer = add_unused_capabilities(offer);
    env.remote_adapter.partner.capabilities = offer;
    env.m_adapter_register_agent.driver.timeout_cycles = timeout_cycles;
  endfunction

  pure virtual protected function adapter_base_sequence create_sequence();

  virtual task run_stimulus();
    start_remote();
    run_sequence();
  endtask

  // Remote uses registers while the link trains
  protected virtual function bit has_training_accesses();
    return 1;
  endfunction

  protected virtual function bit has_late_messages();
    return 0;
  endfunction

  // The only message that arrives late, or undefined for any of them
  protected virtual function sideband_msg_e pick_late_message();
    return SidebandMsgUndefined;
  endfunction

  // Some register requests of the Protocol Layer and the remote are illegal
  protected virtual function bit has_broken_requests();
    return 0;
  endfunction

  protected task start_remote();
    sideband_remote_sequence remote =
        sideband_remote_sequence::type_id::create("remote");
    late_request_sequence late = late_request_sequence::type_id::create("late");
    training_access_sequence early =
        training_access_sequence::type_id::create("early");
    extra_credit_sequence credits =
        extra_credit_sequence::type_id::create("credits");
    remote.adapter = env.remote_adapter.partner;
    remote.answers_rdi = 0;
    remote.answers_training = 0;
    late.may_write = cfg.plays_registers;
    late.with_messages = has_late_messages();
    late.only_message = pick_late_message();
    early.may_write = cfg.plays_registers;
    early.answer_limit = cfg.answer_limit;
    if (!credits.randomize()) `uvm_fatal("randomize", "no solution")
    fork
      credits.start(env.virtual_sequencer);
      remote.start(env.m_remote_agent.sequencer);
      late.start(env.virtual_sequencer);
      if (has_training_accesses()) early.start(env.virtual_sequencer);
    join_none
  endtask

  protected task run_sequence();
    adapter_base_sequence stimulus = create_sequence();
    if (!stimulus.randomize()) `uvm_fatal("randomize", "stimulus")
    stimulus.start(env.virtual_sequencer);
  endtask
endclass
