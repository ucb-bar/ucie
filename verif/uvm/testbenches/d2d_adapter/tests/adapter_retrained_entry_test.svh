// RDI passes through Retrain during the Active entry, with requests open
class adapter_retrained_entry_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_retrained_entry_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_retrained_entry_sequence steps =
        adapter_retrained_entry_sequence::type_id::create("steps");
    steps.link_checker = env.link_checker;
    return steps;
  endfunction
endclass
