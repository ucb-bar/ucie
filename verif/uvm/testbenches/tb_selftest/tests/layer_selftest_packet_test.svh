// Upper Layer accesses the registers and the Adapter of the remote over the
// configuration bus while the link changes its state
class layer_selftest_packet_test
    #(type agent_t = int, type config_t = int) extends
    layer_selftest_test #(agent_t, config_t);
  layer_packet_agent own_side;
  layer_packet_agent remote_side;
  sideband_link_checker link_checker;
  sideband_config packet_cfg;

  localparam int unsigned EXCHANGES = 10;

  `uvm_component_param_utils(layer_selftest_packet_test #(agent_t, config_t))

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    packet_cfg = sideband_config::type_id::create("packet_cfg");
    packet_cfg.has_link_credits = has_link_messages();
    uvm_config_db #(sideband_config)::set(this, "*_side", "cfg", packet_cfg);
    own_side = layer_packet_agent::type_id::create("own_side", this);
    remote_side = layer_packet_agent::type_id::create("remote_side", this);
    link_checker = sideband_link_checker::type_id::create("link_checker", this);
    link_checker.cfg = packet_cfg;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    own_side.bus_sequencer = env.m_upper_agent.sequencer;
    remote_side.bus_sequencer = env.m_lower_agent.sequencer;
    env.m_upper_agent.packet_port.connect(own_side.packet_imp);
    env.m_upper_agent.packet_port.connect(remote_side.packet_imp);
    env.m_upper_agent.packet_port.connect(link_checker.packet_imp);
  endfunction

  // FDI only carries accesses to the registers of this die
  local function bit has_link_messages();
    return upper_cfg.config_location == SidebandLocationRdi;
  endfunction

  virtual task run_stimulus();
    layer_random_upper_sequence upper =
        layer_random_upper_sequence::type_id::create("upper");
    layer_random_lower_sequence lower =
        layer_random_lower_sequence::type_id::create("lower");
    sideband_remote_sequence remote =
        sideband_remote_sequence::type_id::create("remote");
    remote.answers_rdi = 0;
    remote.answers_training = 0;
    if (!upper.randomize()) `uvm_fatal("randomize", "upper")
    upper.has_config = 0;
    lower.has_config = 0;
    fork
      remote.start(remote_side.sequencer);
      lower.start(env.m_lower_agent.sequencer);
    join_none
    fork
      upper.start(env.m_upper_agent.sequencer);
      repeat (EXCHANGES) access_registers();
      if (has_link_messages()) repeat (EXCHANGES) ask_adapter();
    join
    lower.stop();
    #DRAIN_TIME;
  endtask

  // Both tasks return only after the response of the remote
  local task access_registers();
    sideband_register_sequence registers =
        sideband_register_sequence::type_id::create("registers");
    if (!registers.randomize()) `uvm_fatal("randomize", "registers")
    registers.start(own_side.sequencer);
  endtask

  local task ask_adapter();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    randcase
      1: request.message = SidebandMsgLinkMgmtAdapter0ReqActive;
      1: request.message = SidebandMsgLinkMgmtAdapter0ReqL1;
      1: request.message = SidebandMsgLinkMgmtAdapter0ReqLinkReset;
      1: request.message = SidebandMsgLinkMgmtAdapter0ReqDisable;
      1: request.message = SidebandMsgParityFeatureReq;
    endcase
    request.start(own_side.sequencer);
  endtask
endclass
