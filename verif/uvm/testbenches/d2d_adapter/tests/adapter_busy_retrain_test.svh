// Link retrains while the request for Active waits behind other packets
class adapter_busy_retrain_test extends adapter_base_test;
  `uvm_component_utils(adapter_busy_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_busy_retrain_sequence stimulus =
        adapter_busy_retrain_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
