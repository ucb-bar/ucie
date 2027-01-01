// Both layers on one interface, and a passive agent that does the checks
class layer_selftest_env #(type agent_t = int) extends uvm_env;
  layer_config m_upper_agent_cfg;
  layer_config m_lower_agent_cfg;
  layer_config m_watcher_agent_cfg;
  agent_t m_upper_agent;
  agent_t m_lower_agent;
  agent_t m_watcher_agent;
  layer_selftest_scoreboard downward;
  layer_selftest_scoreboard upward;

  // Monitors don't sample an injected fault as it was sent
  bit compares_traffic = 1;

  `uvm_component_param_utils(layer_selftest_env #(agent_t))

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_config_db #(layer_config)::set(this, "m_upper_agent", "cfg", m_upper_agent_cfg);
    uvm_config_db #(layer_config)::set(this, "m_lower_agent", "cfg", m_lower_agent_cfg);
    uvm_config_db #(layer_config)::set(this, "m_watcher_agent", "cfg", m_watcher_agent_cfg);
    m_upper_agent = agent_t::type_id::create("m_upper_agent", this);
    m_lower_agent = agent_t::type_id::create("m_lower_agent", this);
    m_watcher_agent = agent_t::type_id::create("m_watcher_agent", this);
    if (!compares_traffic) return;
    downward = layer_selftest_scoreboard::type_id::create("downward", this);
    downward.direction = LayerDirectionDownward;
    upward = layer_selftest_scoreboard::type_id::create("upward", this);
    upward.direction = LayerDirectionUpward;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!compares_traffic) return;
    m_upper_agent.driver.sent_port.connect(downward.sent_fifo.analysis_export);
    m_lower_agent.driver.sent_port.connect(upward.sent_fifo.analysis_export);
    m_lower_agent.flit_port.connect(downward.flit_fifo.analysis_export);
    m_lower_agent.packet_port.connect(downward.packet_fifo.analysis_export);
    m_upper_agent.flit_port.connect(upward.flit_fifo.analysis_export);
    m_upper_agent.packet_port.connect(upward.packet_fifo.analysis_export);
    m_upper_agent.event_port.connect(downward.event_imp);
    m_upper_agent.event_port.connect(upward.event_imp);
  endfunction
endclass
