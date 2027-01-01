// Remote trains the next link and ends it with LinkReset. FDI has left
// Active with the old link by then, and this die hasn't requested the next one
class adapter_unasked_link_test extends adapter_close_stalls_test;
  `uvm_component_utils(adapter_unasked_link_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_close_stalls_sequence stimulus =
        adapter_close_stalls_sequence::type_id::create("stimulus");
    stimulus.only_passes_active = 1;
    stimulus.answers_soon = 1;
    situation_log::expect_one("unrequested_link_ends_behind_fdi");
    return stimulus;
  endfunction
endclass
