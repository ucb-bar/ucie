// PHY leaves Disabled, LinkReset and LinkError on its own, while the
// Adapter still requests the same state or one of higher priority
class adapter_own_way_out_test extends adapter_base_test;
  `uvm_component_utils(adapter_own_way_out_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_own_way_out_sequence stimulus =
        adapter_own_way_out_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.clock_period = cfg.clock_period;
    return stimulus;
  endfunction
endclass
