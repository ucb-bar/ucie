// LinkReset and Disabled are requested at about the same time
class adapter_both_exits_test extends adapter_base_test;
  `uvm_component_utils(adapter_both_exits_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_both_exits_sequence::type_id::create("stimulus");
  endfunction
endclass
