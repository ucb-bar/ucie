// The remote requests an exit in a training that then fails
class adapter_lost_exit_test extends adapter_base_test;
  `uvm_component_utils(adapter_lost_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_lost_exit_sequence::type_id::create("stimulus");
  endfunction
endclass
