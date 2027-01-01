// Disabled replaces LinkReset on a link that is up, and the PHY stalls close to
// the answer
class adapter_overtaken_exit_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_overtaken_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_open_request_sequence steps =
        adapter_overtaken_exit_sequence::type_id::create("steps");
    steps.shows_scenes = 1;
    return steps;
  endfunction
endclass
