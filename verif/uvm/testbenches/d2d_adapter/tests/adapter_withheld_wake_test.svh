// PHY doesn't answer a wake, so the sideband queues are full
class adapter_withheld_wake_test extends adapter_base_test;
  `uvm_component_utils(adapter_withheld_wake_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_withheld_wake_sequence stimulus =
        adapter_withheld_wake_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.link_checker = env.link_checker;
    return stimulus;
  endfunction
endclass
