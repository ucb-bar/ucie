// Link ends while a refused access is in flight to the registers
class adapter_cut_refusal_test extends adapter_base_test;
  `uvm_component_utils(adapter_cut_refusal_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_broken_requests();
    return 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_cut_refusal_sequence stimulus =
        adapter_cut_refusal_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass
