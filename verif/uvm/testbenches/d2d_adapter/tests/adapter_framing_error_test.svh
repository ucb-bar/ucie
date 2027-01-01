// The PHY reports errors, and each has to reach the Protocol Layer at its place
// in the data
class adapter_framing_error_test extends adapter_base_test;
  `uvm_component_utils(adapter_framing_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_framing_error_sequence::type_id::create("stimulus");
  endfunction
endclass
