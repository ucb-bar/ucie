// Request of the remote arrives as the link ends or starts, or as the Adapter
// answers another one. With a slow remote and a slow layer together the test
// has fewer rounds, as all of them would exceed the time limit of a run
class adapter_crossing_request_test extends adapter_base_test;
  `uvm_component_utils(adapter_crossing_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_crossing_request_sequence stimulus =
        adapter_crossing_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.shows_scenes = 1;
    return stimulus;
  endfunction
endclass
