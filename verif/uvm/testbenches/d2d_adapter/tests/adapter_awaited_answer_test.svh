// The remote requests LinkReset and Disabled, without other traffic
class adapter_awaited_answer_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_awaited_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_awaited_answer_sequence steps =
        adapter_awaited_answer_sequence::type_id::create("steps");
    steps.remote_timeout = cfg.answer_limit;
    return steps;
  endfunction
endclass
