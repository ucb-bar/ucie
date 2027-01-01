// Both dies start the link, send random traffic and respond to each other.
// Checks that all packets arrive unchanged
class sideband_selftest_random_test extends agent_base_test;
  sideband_selftest_env env;
  sideband_config left_cfg;
  sideband_config right_cfg;
  sideband_remote_sequence left_remote;
  sideband_remote_sequence right_remote;

  // Long enough to complete the transmission of the slowest response
  localparam time DRAIN_TIME = 10us;

  // Every request must get its response within this time
  localparam realtime RESPONSE_LIMIT = 8ms;

  `uvm_component_utils(sideband_selftest_random_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    left_cfg = sideband_config::type_id::create("left_cfg");
    right_cfg = sideband_config::type_id::create("right_cfg");
    configure();
    env = sideband_selftest_env::type_id::create("env", this);
    env.m_left_agent_cfg = left_cfg;
    env.m_right_agent_cfg = right_cfg;
    env.m_watcher_agent_cfg = make_watcher();
  endfunction

  local function sideband_config make_watcher();
    sideband_config watcher_cfg;
    if (!$cast(watcher_cfg, right_cfg.clone()))
      `uvm_fatal("clone", "not a sideband_config")
    watcher_cfg.is_active = UVM_PASSIVE;
    watcher_cfg.has_checks = 1;
    watcher_cfg.has_coverage = 1;
    return watcher_cfg;
  endfunction

  protected virtual function void configure();
    left_cfg.response_limit = RESPONSE_LIMIT;
    right_cfg.response_limit = RESPONSE_LIMIT;

    // Passive agent samples the same signals as these two, and does the
    // checks
    left_cfg.sends_reserved_bits = $urandom_range(1);
    right_cfg.sends_reserved_bits = left_cfg.sends_reserved_bits;
    left_cfg.checks_reserved_fields = !left_cfg.sends_reserved_bits;
    right_cfg.checks_reserved_fields = !left_cfg.sends_reserved_bits;
    left_cfg.has_checks = 0;
    left_cfg.has_coverage = 0;
    right_cfg.has_checks = 0;
    right_cfg.has_coverage = 0;
  endfunction

  virtual task run_stimulus();
    if (left_cfg.transport == SidebandTransportSerial) initialize_link();
    start_remotes();

    // Both dies enter Active first, as the RDI messages assume a trained link
    left_remote.rdi.link_trained();
    right_remote.rdi.link_trained();
    fork
      send_traffic(env.m_left_agent.sequencer);
      send_traffic(env.m_right_agent.sequencer);
      leave_active(env.m_left_agent.sequencer);
    join
    #DRAIN_TIME;
  endtask

  protected task initialize_link();
    sideband_initialize_sequence left_start =
        sideband_initialize_sequence::type_id::create("left_start");
    sideband_initialize_sequence right_start =
        sideband_initialize_sequence::type_id::create("right_start");
    fork
      left_start.start(env.m_left_agent.sequencer);
      right_start.start(env.m_right_agent.sequencer);
    join
  endtask

  protected task start_remotes();
    left_remote = sideband_remote_sequence::type_id::create("left_remote");
    right_remote = sideband_remote_sequence::type_id::create("right_remote");
    fork
      left_remote.start(env.m_left_agent.sequencer);
      right_remote.start(env.m_right_agent.sequencer);
    join_none

    // Remotes receive packets from the next time step on
    #1ns;
  endtask

  protected task send_traffic(sideband_sequencer sequencer);
    sideband_random_sequence traffic =
        sideband_random_sequence::type_id::create("traffic");
    if (!traffic.randomize()) `uvm_fatal("randomize", "traffic")
    traffic.start(sequencer);
  endtask

  protected task leave_active(sideband_sequencer sequencer);
    sideband_msg_e exits[4] = '{
      SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
      SidebandMsgLinkMgmtRdiReqDisable, SidebandMsgLinkMgmtRdiReqLinkError};
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    left_remote.rdi.wait_for_active();
    right_remote.rdi.wait_for_active();
    request.message = $urandom_range(1) ? SidebandMsgLinkMgmtRdiReqL1
                                        : SidebandMsgLinkMgmtRdiReqL2;
    request.start(sequencer);
    request.message = exits[$urandom_range($size(exits) - 1)];
    request.start(sequencer);
  endtask
endclass
