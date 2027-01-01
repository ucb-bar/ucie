// Receive clock has single edges between pauses while both dies agree on an
// exit
class adapter_lone_edge_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_lone_edge_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    leave_clock_to_sequence();
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_lone_edge_sequence::type_id::create("steps");
  endfunction
endclass
