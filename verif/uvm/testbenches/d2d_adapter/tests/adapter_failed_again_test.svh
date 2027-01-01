// RDI enters LinkError again or goes down before FDI could follow it out of the
// first LinkError
class adapter_failed_again_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_failed_again_test)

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

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_failed_again_sequence steps =
        adapter_failed_again_sequence::type_id::create("steps");
    if (!$cast(steps.driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not replaced")
    return steps;
  endfunction

  protected virtual function int unsigned slow_percent();
    return ALWAYS;
  endfunction
endclass
