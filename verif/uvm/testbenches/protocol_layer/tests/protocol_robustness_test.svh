// Behavior that no legal Adapter has. These runs show that the block recovers,
// and don't count for any rule of the spec.
virtual class protocol_robustness_test extends protocol_base_test;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    count_no_coverage();
  endfunction
endclass
