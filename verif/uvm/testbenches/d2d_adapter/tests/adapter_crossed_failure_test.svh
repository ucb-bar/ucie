// RDI enters LinkError again just as FDI leaves it
class adapter_crossed_failure_test extends adapter_failed_again_test;
  `uvm_component_utils(adapter_crossed_failure_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_crossed_failure_sequence steps =
        adapter_crossed_failure_sequence::type_id::create("steps");
    if (!$cast(steps.driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not replaced")
    return steps;
  endfunction
endclass
