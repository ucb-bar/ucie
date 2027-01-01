// Resets the controller alone, once in a LinkError whose status bits software
// has cleared. The remote leaves some accesses open, so that a reset interrupts
// them
class register_controller_reset_test extends register_base_test;
  `uvm_component_utils(register_controller_reset_test)

  localparam int unsigned SILENT_PERCENT = 50;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_remote_agent_cfg.silent_percent = SILENT_PERCENT;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return create_controller_reset_sequence();
  endfunction
endclass
