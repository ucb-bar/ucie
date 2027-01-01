// RDI is up for the next Link while the receiver of the Protocol Layer is still
// open for the old one
class adapter_late_stop_test extends adapter_held_stall_test;
  `uvm_component_utils(adapter_late_stop_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_late_stop_sequence stimulus =
        adapter_late_stop_sequence::type_id::create("stimulus");
    if (!$cast(stimulus.driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not replaced")
    return stimulus;
  endfunction
endclass
