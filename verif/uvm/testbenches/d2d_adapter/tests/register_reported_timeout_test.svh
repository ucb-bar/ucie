// Remote doesn't answer, and the timeout has to show on the pin that
// software selected
class register_reported_timeout_test extends register_dead_remote_test;
  `uvm_component_utils(register_reported_timeout_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_dead_remote_sequence stimulus;
    if (!$cast(stimulus, super.create_register_sequence()))
      `uvm_fatal("stimulus", "expected the sequence of a dead remote")
    stimulus.is_let_through = 1;
    return stimulus;
  endfunction
endclass
