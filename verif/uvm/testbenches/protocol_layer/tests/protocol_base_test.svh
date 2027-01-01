// Environment with the settings that all tests share. Each test selects a
// sequence.
virtual class protocol_base_test extends agent_base_test;
  protocol_env env;
  protocol_env_config cfg;
  virtual clock_reset_if clock_reset_vif;
  receive_clock_driver receive_clock;
  clock_starter receive_start;
  transmit_clock_driver transmit_clock;
  clock_starter transmit_start;
  protected transmit_clock_habit_e transmit_habit;
  local rule_id_annotator annotator;

  localparam realtime CLOCK_PERIOD = 1ns;

  // Specified minimum of 16 ms for LinkError would exceed the run time
  localparam int unsigned LINKERROR_CLOCKS = 100;
  localparam int unsigned MICROSECOND_CLOCKS = 100;

  localparam int unsigned SLOW_PERCENT = 25;
  localparam int unsigned ALWAYS_ON_PERCENT = 12;
  localparam int unsigned PARKS_PERCENT = 50;
  localparam int unsigned LATE_EDGES_PERCENT = 50;
  localparam int unsigned ALL_SAME_PERCENT = 8;
  localparam int unsigned STALLS_AGAIN_PERCENT_MOST = 50;
  localparam time LONG_LIMIT = 10ms;
  localparam int unsigned DRAWS_APART_MOST = 1000;

  // Word of 64 bytes takes 8 ns at the lowest speed of the build with a
  // control clock of 800 MHz. The testbench keeps the ratio with a control
  // clock of 1 GHz.
  localparam realtime SLOWEST_TRANSMIT = 6.4ns;

  // Block supports at most eight receive clock edges in one control clock
  localparam realtime FASTEST_RECEIVE = 0.125ns;
  localparam realtime FASTEST_TRANSMIT = 0.25ns;
  localparam realtime RESOLUTION = 1ps;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(LONG_LIMIT);
    if (!uvm_config_db #(virtual clock_reset_if)::get(
            this, "", "clock_reset_vif", clock_reset_vif))
      `uvm_fatal("no_interface", "no clock_reset_if named clock_reset_vif")
    annotator = rule_id_annotator::type_id::create("annotator");
    uvm_report_cb::add(null, annotator);
    cfg = protocol_env_config::type_id::create("cfg");
    draw_apart();
    configure();
    fdi_adapter_driver::type_id::set_type_override(
        protocol_adapter_driver::get_type());
    uvm_config_db #(bit)::set(this, "*", "sends_in_linkerror",
                              sends_in_linkerror());
    if (cfg.has_separate_clocks()) separate_clocks();
    env = protocol_env::type_id::create("env", this);
    env.cfg = cfg;
    add_second_catch();
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    if (protocol_fault_pkg::quiet_clocks == 0)
      protocol_fault_pkg::quiet_clocks =
          int'(cfg.patience() / cfg.clock_period) + 1;
  endfunction

  // Registered before the shared catcher, which renames the messages it
  // tolerates
  local function void add_second_catch();
    protocol_second_catch second;
    string listed;

    // Without its fault a run has no expected error
    if (catcher == null || leaves_fault_out) return;
    if (!$value$plusargs("or_expect=%s", listed)) return;
    second = protocol_second_catch::type_id::create("second");
    uvm_split_string(listed, ",", second.ids);
    second.caught = catcher.caught;
    uvm_report_cb::add(null, second, UVM_PREPEND);
  endfunction

  // Fault in the design may never reach a state in which it has an effect
  protected virtual function bit was_injected();
    return !protocol_fault_pkg::is_in_design || protocol_fault_pkg::moments != 0;
  endfunction

  // With the same seed all tests would draw the same clocks and settings. Each
  // test and each fault therefore starts at its own position in the random
  // sequence. The control run of a fault uses the same position.
  local function void draw_apart();
    string names[3];
    int unsigned draws = 0;
    names[0] = get_type_name();
    void'($value$plusargs("forwarded_clock=%s", names[1]));
    void'($value$plusargs("error=%s", names[2]));
    names[2] = protocol_fault_key(names[2]);
    foreach (names[i])
      for (int k = 0; k < names[i].len(); k++)
        draws = (31 * draws + names[i].getc(k)) % DRAWS_APART_MOST;
    repeat (draws) void'($urandom());
  endfunction

  // Each direction has its own speed, close to the control clock or very
  // different
  local function void separate_clocks();
    cfg.transmit_period = draw_period(FASTEST_TRANSMIT, SLOWEST_TRANSMIT);
    cfg.receive_period = draw_period(FASTEST_RECEIVE, SLOWEST_TRANSMIT);
    if (happens(ALL_SAME_PERCENT)) begin
      cfg.transmit_period = cfg.clock_period;
      cfg.receive_period = cfg.clock_period;
    end
    clock_reset_vif.separate_clocks(cfg.transmit_period / 2,
                                    cfg.receive_period / 2);
    cfg.m_fdi_agent_cfg.crossing_edges = protocol_env_config::CROSSING_EDGES;
    if (happens(LATE_EDGES_PERCENT))
      crossing_skew_pkg::late_percent = $urandom_range(100);

    // Always drawn, so the other random values of a run don't depend on the
    // option
    void'($value$plusargs("late_percent=%d", crossing_skew_pkg::late_percent));
    `uvm_info("clocks", $sformatf("transmit %0t receive %0t, late %0d percent",
                                  cfg.transmit_period, cfg.receive_period,
                                  crossing_skew_pkg::late_percent), UVM_LOW)
    set_up_receive_clock();
    set_up_transmit_clock();
  endfunction

  // Clock runs before the link is up, and stops between words in some runs
  protected virtual function void set_up_receive_clock();
    receive_start = create_starter("receive_start");
    if (chooses_gated_clock()) park_receive_clock();
  endfunction

  // Forwarded clock of the remote stops between words, or runs freely
  local function bit chooses_gated_clock();
    string mode;
    if (!$value$plusargs("forwarded_clock=%s", mode))
      return happens(PARKS_PERCENT);
    if (!(mode inside {"gated", "free_running"}))
      `uvm_fatal("forwarded_clock", {"no such mode: ", mode})
    return mode == "gated";
  endfunction

  local function void set_up_transmit_clock();
    transmit_habit = choose_transmit_clock_habit();
    transmit_start = create_starter("transmit_start");
    `uvm_info("clocks", transmit_habit.name(), UVM_LOW)
    if (transmit_habit == TransmitClockHabitStops) count_no_coverage();
    if (transmit_habit != TransmitClockHabitRuns)
      park_transmit_clock(transmit_habit);
  endfunction

  // Behavior that the spec excludes must not close a coverage hole
  protected function void count_no_coverage();
    cfg.has_rule_coverage = 0;
    cfg.m_fdi_agent_cfg.has_coverage = 0;
    cfg.m_protocol_user_agent_cfg.has_coverage = 0;
  endfunction

  // Clock that stops permanently can hide a check that counts its edges, so
  // most runs with a parked clock use the pausing one. Runs that measure code
  // coverage use "real", which excludes all behavior that no PHY has.
  local function transmit_clock_habit_e choose_transmit_clock_habit();
    string name;
    if ($value$plusargs("transmit_clock=%s", name)) begin
      case (name)
        "runs":   return TransmitClockHabitRuns;
        "pauses": return TransmitClockHabitPauses;
        "stops":  return TransmitClockHabitStops;
        "real":
          return $urandom_range(1) ? TransmitClockHabitRuns
                                   : TransmitClockHabitPauses;
        default: `uvm_fatal("transmit_clock", {"no such habit: ", name})
      endcase
    end
    randcase
      40: return TransmitClockHabitRuns;
      40: return TransmitClockHabitPauses;
      20: return TransmitClockHabitStops;
    endcase
  endfunction

  protected function void park_transmit_clock(transmit_clock_habit_e habit);
    if (transmit_clock == null)
      transmit_clock = transmit_clock_driver::type_id::create("transmit_clock",
                                                              this);
    transmit_clock.clock_reset_vif = clock_reset_vif;
    if (habit == TransmitClockHabitPauses) transmit_clock.runs_for_words_only = 0;
    transmit_start.clock_start_vif.rests_anywhere = habit == TransmitClockHabitStops;
  endfunction

  // From here on the clock only has the edges that are needed
  protected function void stop_transmit_clock();
    if (transmit_clock == null) clock_reset_vif.transmit_clock_runs = 0;
    else transmit_clock.runs_for_words_only = 1;
  endfunction

  local function clock_starter create_starter(string name);
    virtual clock_start_if clock_start_vif;
    if (!uvm_config_db #(virtual clock_start_if)::get(
            this, "", {name, "_vif"}, clock_start_vif))
      `uvm_fatal("no_interface", {"no interface named ", name, "_vif"})
    uvm_config_db #(virtual clock_start_if)::set(
        this, "*", {"awaited_", name}, clock_start_vif);
    create_starter = clock_starter::type_id::create(name, this);
    create_starter.clock_start_vif = clock_start_vif;
  endfunction

  protected function void park_receive_clock();
    receive_clock = receive_clock_driver::type_id::create("receive_clock",
                                                          this);
    receive_clock.clock_reset_vif = clock_reset_vif;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (cfg.has_separate_clocks())
      `uvm_info("clocks", $sformatf("%0d crossings were an edge late",
                                    crossing_skew_pkg::late_edges), UVM_LOW)
  endfunction

  // Both edges of the clock are on the time grid, so the phase between this
  // clock and the control clock keeps changing
  local function realtime draw_period(realtime fastest, realtime slowest);
    int unsigned least = int'(fastest / (2 * RESOLUTION));
    int unsigned most = int'(slowest / (2 * RESOLUTION));
    int unsigned usual = int'(cfg.clock_period / (2 * RESOLUTION));
    randcase
      2: return cfg.clock_period;
      3: return 2 * RESOLUTION * $urandom_range(usual + usual / 4,
                                                usual - usual / 4);
      3: return 2 * RESOLUTION * $urandom_range(usual, least);
      3: return 2 * RESOLUTION * $urandom_range(most, usual);
      1: return 2 * RESOLUTION * least;
      1: return 2 * RESOLUTION * most;
    endcase
  endfunction

  protected virtual function void configure();
    bit is_slow = happens(SLOW_PERCENT);
    cfg.clock_period = CLOCK_PERIOD;
    cfg.transmit_period = CLOCK_PERIOD;
    cfg.receive_period = CLOCK_PERIOD;
    cfg.m_fdi_agent_cfg.has_separate_clocks = verif_cfg_pkg::SEPARATE != 0;
    cfg.m_fdi_agent_cfg.has_retimer_pins = 0;
    cfg.m_fdi_agent_cfg.data_bytes = WORD_BYTES;
    cfg.m_fdi_agent_cfg.config_width = verif_cfg_pkg::NC;
    cfg.m_fdi_agent_cfg.upper_config_credits = verif_cfg_pkg::CREDITS;
    cfg.m_fdi_agent_cfg.lower_config_credits = verif_cfg_pkg::CREDITS;
    cfg.m_fdi_agent_cfg.linkerror_residency = LINKERROR_CLOCKS;
    cfg.m_fdi_agent_cfg.clocks_per_microsecond = MICROSECOND_CLOCKS;
    cfg.m_fdi_agent_cfg.vary_habits(is_slow);
    cfg.m_fdi_agent_cfg.early_training_percent = $urandom_range(100);
    cfg.m_fdi_agent_cfg.exit_after_training_percent = $urandom_range(100);
    if ($urandom_range(1)) cfg.m_fdi_agent_cfg.ends_itself_percent = $urandom_range(100);
    cfg.m_fdi_agent_cfg.holds_clock_request = happens(ALWAYS_ON_PERCENT);
    cfg.m_fdi_agent_cfg.loses_no_data = has_whole_words() && $urandom_range(1);
    cfg.m_protocol_user_agent_cfg.vary_habits(is_slow);
    if (!cfg.has_separate_clocks())
      cfg.stalls_again_percent = $urandom_range(STALLS_AGAIN_PERCENT_MOST);
  endfunction

  // Adapter may deliver all its words before a change of state, and continue
  // after a LinkError. After a framing error it can't, as no data follows that
  // error.
  protected virtual function bit has_whole_words();
    return 0;
  endfunction

  // LinkError comes without a warning, so words on a separate clock stop later.
  // With one clock the receiver doesn't count as active in that state.
  protected virtual function bit sends_in_linkerror();
    return cfg.has_separate_clocks() && $urandom_range(1);
  endfunction

  protected virtual function void note_early_end();
    cfg.was_cut_short = 1;
  endfunction

  pure virtual protected function protocol_base_sequence create_sequence();

  virtual task run_stimulus();
    protocol_base_sequence stimulus = create_sequence();
    if (!stimulus.randomize()) `uvm_fatal("randomize", "stimulus")
    stimulus.start(env.virtual_sequencer);
  endtask
endclass
