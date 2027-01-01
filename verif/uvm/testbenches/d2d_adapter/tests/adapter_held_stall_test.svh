// Protocol Layer holds an acknowledged stall for longer than LinkError
// lasts
class adapter_held_stall_test extends adapter_base_test;
  `uvm_component_utils(adapter_held_stall_test)

  localparam int unsigned ALWAYS = 100;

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

  protected virtual function adapter_base_sequence create_sequence();
    adapter_held_stall_sequence stimulus =
        adapter_held_stall_sequence::type_id::create("stimulus");
    if (!$cast(stimulus.driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not replaced")
    return stimulus;
  endfunction

  // Protocol Layer takes longer than the short timeouts of the build
  protected virtual function int unsigned slow_percent();
    return ALWAYS;
  endfunction
endclass
