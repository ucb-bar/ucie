// Resets at chosen moments, without other traffic
class adapter_reset_moment_test extends adapter_base_test;
  `uvm_component_utils(adapter_reset_moment_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_reset_moment_sequence stimulus =
        adapter_reset_moment_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
