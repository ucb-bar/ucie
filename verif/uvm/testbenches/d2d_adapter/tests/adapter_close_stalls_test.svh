// Stalls follow each other as closely as the Protocol Layer allows
class adapter_close_stalls_test extends adapter_base_test;
  `uvm_component_utils(adapter_close_stalls_test)

  localparam int unsigned ALWAYS = 100;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    allow_close_stalls();
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_close_stalls_sequence::type_id::create("stimulus");
  endfunction

  // Protocol Layer takes longer than the short timeouts of the build
  protected virtual function int unsigned slow_percent();
    return ALWAYS;
  endfunction
endclass
