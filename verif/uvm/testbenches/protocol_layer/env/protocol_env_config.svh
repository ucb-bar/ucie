// Settings of the whole environment
class protocol_env_config extends uvm_object;
  fdi_config m_fdi_agent_cfg;
  protocol_user_config m_protocol_user_agent_cfg;

  // Cleared if no legal Adapter could behave like this test. Such a run shows
  // that the block is robust, but doesn't count as evidence for the rules of
  // the spec.
  bit has_rule_coverage = 1;

  // Set if a run stops early, so the design may still have pending responses
  bit was_cut_short;

  // How often a stall without a change of state is followed by another one that
  // starts in the clock in which the acknowledge falls. Both pins use the same
  // clock on FDI, so a design with separate data clocks can't observe that.
  int unsigned stalls_again_percent = 0;

  // Number of next stalls that do this in every case
  int unsigned stalls_to_repeat = 0;

  // Number of trainings that fail, each in a Reset without other events
  int unsigned trainings_to_fail = 0;

  realtime clock_period = 1ns;
  realtime transmit_period = 1ns;
  realtime receive_period = 1ns;

  // Spec sets no limit for most responses and only requires that they
  // occur. The testbench stops waiting after this many of the slowest clocks
  // plus this many of its own longest delays.
  localparam int unsigned PATIENCE_CLOCKS = 500;
  localparam int unsigned PATIENCE_WAITS = 10;

  // Path through several states takes this many responses in sequence. An
  // Adapter that cancels four out of five transitions still completes one
  // within the second number of attempts.
  localparam int unsigned ANSWERS_MOST = 10;
  localparam int unsigned TRIES_MOST = 40;

  // One direction of the round trip that the design guarantees between two
  // clocks, which is a synchronizer of three flops with one edge that may be
  // late
  localparam int unsigned CROSSING_EDGES = 4;

  `uvm_object_utils(protocol_env_config)

  function new(string name = "");
    super.new(name);
    m_fdi_agent_cfg = fdi_config::type_id::create("m_fdi_agent_cfg");
    m_fdi_agent_cfg.role = LayerRoleLower;
    m_protocol_user_agent_cfg = protocol_user_config::type_id::create(
        "m_protocol_user_agent_cfg");
  endfunction

  function bit has_separate_clocks();
    return m_fdi_agent_cfg.has_separate_clocks;
  endfunction

  function bit wants_stall_again();
    if (stalls_to_repeat == 0) return happens(stalls_again_percent);
    stalls_to_repeat--;
    return 1;
  endfunction

  local function realtime slowest_period();
    slowest_period = clock_period;
    if (transmit_period > slowest_period) slowest_period = transmit_period;
    if (receive_period > slowest_period) slowest_period = receive_period;
  endfunction

  local function int unsigned longest_wait();
    random_delay delays[$] = '{m_fdi_agent_cfg.acknowledge_delay, m_fdi_agent_cfg.transition_delay,
                               m_fdi_agent_cfg.gap_delay, m_fdi_agent_cfg.early_release_gap,
                               m_protocol_user_agent_cfg.gap_delay};
    longest_wait = 0;
    foreach (delays[i])
      if (delays[i].maximum > longest_wait) longest_wait = delays[i].maximum;
  endfunction

  // Time limit for an event without a limit in the spec
  function realtime patience();
    return slowest_period() *
           (PATIENCE_CLOCKS + PATIENCE_WAITS * longest_wait());
  endfunction

  // Time limit for reaching a state, which may take several transitions
  function realtime longest_way();
    return ANSWERS_MOST * patience() +
           TRIES_MOST * m_fdi_agent_cfg.carry_on_time.maximum * slowest_period();
  endfunction
endclass
