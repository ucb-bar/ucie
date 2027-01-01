// Software reads the status while RDI is up for a new link and the Protocol
// Layer hasn't left the old one yet
class register_late_stop_test extends register_base_test;
  localparam int unsigned ALWAYS = 100;

  `uvm_component_utils(register_late_stop_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    fdi_protocol_driver::type_id::set_type_override(
        held_stall_protocol_driver::get_type());
    super.build_phase(phase);
  endfunction

  protected virtual function void configure();
    super.configure();
    allow_close_stalls();
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_status_sequence stimulus =
        register_status_sequence::type_id::create("stimulus");
    adapter_late_stop_sequence events =
        adapter_late_stop_sequence::type_id::create("events");
    if (!$cast(events.driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not replaced")
    stimulus.events = events;
    return stimulus;
  endfunction

  // Protocol Layer takes longer than the short timeouts of the build
  protected virtual function int unsigned slow_percent();
    return ALWAYS;
  endfunction
endclass
