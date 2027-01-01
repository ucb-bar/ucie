// Registers report a fatal error, and pl_trainerror has to stay high until
// the Link has been in LinkError and Reset
class adapter_fatal_error_test extends adapter_base_test;
  `uvm_component_utils(adapter_fatal_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_fatal_error_sequence stimulus =
        adapter_fatal_error_sequence::type_id::create("stimulus");
    stimulus.registers = env.m_adapter_register_agent.driver;
    return stimulus;
  endfunction
endclass
