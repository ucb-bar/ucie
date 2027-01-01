// Capabilities of the two dies don't match, so the Link must stay down
// until they do
class adapter_failed_exchange_test extends adapter_base_test;
  `uvm_component_utils(adapter_failed_exchange_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_failed_exchange_sequence stimulus =
        adapter_failed_exchange_sequence::type_id::create("stimulus");
    stimulus.registers = env.m_adapter_register_agent.driver;
    return stimulus;
  endfunction
endclass
