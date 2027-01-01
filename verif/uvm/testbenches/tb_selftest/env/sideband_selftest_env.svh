// Two dies on one link, and a passive agent that samples the same signals as
// the left one
class sideband_selftest_env extends uvm_env;
  sideband_config m_left_agent_cfg;
  sideband_config m_right_agent_cfg;
  sideband_config m_watcher_agent_cfg;
  sideband_agent m_left_agent;
  sideband_agent m_right_agent;
  sideband_agent m_watcher_agent;
  sideband_selftest_scoreboard to_right;
  sideband_selftest_scoreboard to_left;

  // Monitors don't sample an injected fault as it was sent
  bit compares_packets = 1;

  `uvm_component_utils(sideband_selftest_env)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_config_db #(sideband_config)::set(this, "m_left_agent", "cfg", m_left_agent_cfg);
    uvm_config_db #(sideband_config)::set(this, "m_right_agent", "cfg", m_right_agent_cfg);
    uvm_config_db #(sideband_config)::set(this, "m_watcher_agent", "cfg", m_watcher_agent_cfg);
    m_left_agent = sideband_agent::type_id::create("m_left_agent", this);
    m_right_agent = sideband_agent::type_id::create("m_right_agent", this);
    m_watcher_agent = sideband_agent::type_id::create("m_watcher_agent", this);
    if (!compares_packets) return;
    to_right = sideband_selftest_scoreboard::type_id::create("to_right", this);
    to_left = sideband_selftest_scoreboard::type_id::create("to_left", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!compares_packets) return;
    m_left_agent.driver.sent_port.connect(to_right.sent_fifo.analysis_export);
    m_right_agent.monitor.to_remote_port.connect(to_right.seen_fifo.analysis_export);
    m_right_agent.driver.sent_port.connect(to_left.sent_fifo.analysis_export);
    m_left_agent.monitor.to_remote_port.connect(to_left.seen_fifo.analysis_export);
  endfunction
endclass
