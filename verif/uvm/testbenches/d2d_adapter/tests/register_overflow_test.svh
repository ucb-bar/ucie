// Protocol Layer or the PHY overflows a sideband buffer of the Adapter
class register_overflow_test extends register_base_test;
  `uvm_component_utils(register_overflow_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    expected_error_catcher flood_errors =
        expected_error_catcher::type_id::create("flood_errors");
    super.build_phase(phase);
    flood_errors.tolerated_ids = config_flood_sequence::SIDE_EFFECTS;
    uvm_report_cb::add(null, flood_errors);
  endfunction

  protected virtual function void configure();
    super.configure();

    // Answers during a flood can belong to any request with their tag, so all
    // requests have to be identical in these bits
    cfg.m_fdi_agent_cfg.sends_reserved_bits = 0;
    cfg.m_rdi_agent_cfg.sends_reserved_bits = 0;
    cfg.m_fdi_agent_cfg.error_injection_enabled = 1;
    cfg.m_rdi_agent_cfg.error_injection_enabled = 1;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_overflow_sequence stimulus =
        register_overflow_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
