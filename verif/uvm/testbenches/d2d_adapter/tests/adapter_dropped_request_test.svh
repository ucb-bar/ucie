// Link ends while the request for Active waits behind a completion
class adapter_dropped_request_test extends adapter_base_test;
  local uvm_tlm_analysis_fifo #(sideband_packet) seen_packets;

  `uvm_component_utils(adapter_dropped_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    seen_packets = new("seen_packets", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.m_rdi_agent.packet_port.connect(seen_packets.analysis_export);
  endfunction

  // With its clock already running the PHY lowers pl_inband_pres right after
  // the state, and a message that waits for the bus is lost with it
  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.holds_clock_request = 0;
    cfg.m_rdi_agent_cfg.acknowledge_delay.set_range(0, 0);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_dropped_request_sequence stimulus =
        adapter_dropped_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.shows_scenes = 1;
    stimulus.clock_period = cfg.clock_period;
    stimulus.registers = env.m_register_target_agent.driver;
    stimulus.seen_packets = seen_packets;
    return stimulus;
  endfunction
endclass
