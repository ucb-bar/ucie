// The PHY stalls RDI many times and stays in Active
class adapter_lone_stall_test extends adapter_base_test;
  `uvm_component_utils(adapter_lone_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_lone_stall_sequence::type_id::create("stimulus");
  endfunction
endclass
