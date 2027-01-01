// Upper Layer enters every state while the Lower Layer creates its own
// events
class layer_selftest_test
    #(type agent_t = int, type config_t = int) extends
    agent_base_test;
  layer_selftest_env #(agent_t) env;
  layer_config upper_cfg;
  layer_config lower_cfg;
  virtual clock_reset_if clock_reset_vif;

  // Short enough for many visits to LinkError in one run
  localparam int unsigned LINKERROR_RESIDENCY = 100;
  localparam int unsigned CLOCKS_PER_MICROSECOND = 100;
  localparam int unsigned CONFIG_CREDITS_MOST = 8;
  localparam int unsigned CONFIG_WIDTHS[3] = '{8, 16, 32};
  localparam int unsigned FLIT_BEATS_MOST = 4;
  localparam int unsigned ALWAYS_ON_PERCENT = 12;
  localparam int unsigned HALF_THE_TIME = 50;
  localparam time DRAIN_TIME = 1us;

  `uvm_component_param_utils(layer_selftest_test #(agent_t, config_t))

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual clock_reset_if)::get(
            this, "", "clock_reset_vif", clock_reset_vif))
      `uvm_fatal("no_interface", "no clock_reset_if named clock_reset_vif")
    upper_cfg = config_t::type_id::create("upper_cfg");
    lower_cfg = config_t::type_id::create("lower_cfg");
    configure();
    env = layer_selftest_env #(agent_t)::type_id::create("env", this);
    env.m_upper_agent_cfg = upper_cfg;
    env.m_lower_agent_cfg = lower_cfg;
    env.m_watcher_agent_cfg = make_watcher();
  endfunction

  // All monitors sample the same pins, so only this one does the checks
  local function layer_config make_watcher();
    layer_config watcher_cfg;
    if (!$cast(watcher_cfg, upper_cfg.clone()))
      `uvm_fatal("clone", "not a layer_config")
    watcher_cfg.is_active = UVM_PASSIVE;
    watcher_cfg.has_checks = 1;
    watcher_cfg.has_coverage = 1;
    return watcher_cfg;
  endfunction

  protected virtual function void configure();
    int unsigned beats = $urandom_range(FLIT_BEATS_MOST, 1);
    int unsigned width =
        CONFIG_WIDTHS[$urandom_range($size(CONFIG_WIDTHS) - 1)];
    int unsigned upper_credits = $urandom_range(CONFIG_CREDITS_MOST, 1);
    int unsigned lower_credits = $urandom_range(CONFIG_CREDITS_MOST, 1);
    bit sets_reserved = $urandom_range(1);
    layer_config both[2] = '{upper_cfg, lower_cfg};
    foreach (both[i]) begin
      both[i].vary_habits();
      both[i].sends_reserved_bits = sets_reserved;
      both[i].checks_reserved_fields = !sets_reserved;
      both[i].flit_beats = beats;
      both[i].config_width = width;
      both[i].upper_config_credits = upper_credits;
      both[i].lower_config_credits = lower_credits;
      both[i].linkerror_residency = LINKERROR_RESIDENCY;
      both[i].clocks_per_microsecond = CLOCKS_PER_MICROSECOND;
      both[i].holds_clock_request = happens(ALWAYS_ON_PERCENT);
      both[i].has_checks = 0;
      both[i].has_coverage = 0;
    end
    lower_cfg.role = LayerRoleLower;
    lower_cfg.sends_in_stall = $urandom_range(1);

    // Spec allows a lower layer to stall in LinkError, and an upper layer
    // to be slow to clean up. A fault in the data needs an Upper Layer that
    // cleans up at once
    both[0].may_stall_in_linkerror = 1;
    both[1].may_stall_in_linkerror = 1;
    if ($test$plusargs("error=") || happens(HALF_THE_TIME)) return;
    both[0].holds_word_percent = HALF_THE_TIME;
    both[1].stall_in_linkerror_percent = HALF_THE_TIME;
  endfunction

  virtual task run_stimulus();
    layer_random_upper_sequence upper =
        layer_random_upper_sequence::type_id::create("upper");
    layer_random_lower_sequence lower =
        layer_random_lower_sequence::type_id::create("lower");
    if (!upper.randomize()) `uvm_fatal("randomize", "upper")
    fork
      begin
        upper.start(env.m_upper_agent.sequencer);
        lower.stop();
      end
      lower.start(env.m_lower_agent.sequencer);
    join
    #DRAIN_TIME;
  endtask
endclass
