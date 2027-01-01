// Brings the Link up many times, each time after a different exit
class adapter_bring_up_test extends adapter_base_test;
  `uvm_component_utils(adapter_bring_up_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit may_wait_for_ever();
    return 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_bring_up_sequence::type_id::create("stimulus");
  endfunction
endclass
