// Layers around the Adapter break the stall handshake. The Adapter still
// has to follow the handshake itself, and the link has to work again afterwards
class adapter_broken_stall_test extends adapter_base_test;
  localparam realtime CROSSING_TIME = 8ns;

  `uvm_component_utils(adapter_broken_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    broken_stall_catcher excuses =
        broken_stall_catcher::type_id::create("excuses");
    super.connect_phase(phase);
    excuses.fdi = env.m_fdi_agent;
    excuses.rdi = env.m_rdi_agent;
    excuses.crossing_time = CROSSING_TIME;
    uvm_report_cb::add(null, excuses);
  endfunction

  protected virtual function int unsigned slow_percent();
    return 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_broken_stall_sequence stimulus =
        adapter_broken_stall_sequence::type_id::create("stimulus");
    stimulus.timeout = timeout_cycles;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    situation_log::expect_one("protocol_layer_breaks_stall");
    situation_log::expect_one("phy_breaks_stall");
    if (env.m_fdi_agent.driver.last_broken_stall() != 0)
      situation_log::note("protocol_layer_breaks_stall");
    if (env.m_rdi_agent.driver.last_broken_stall() != 0)
      situation_log::note("phy_breaks_stall");
  endfunction
endclass
