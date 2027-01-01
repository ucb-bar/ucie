// Disabled is requested while an Active request before it hasn't left yet
class adapter_queued_request_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_queued_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_queued_request_sequence steps =
        adapter_queued_request_sequence::type_id::create("steps");
    steps.shows_scenes = 1;
    steps.requests_at_once = cfg.limits_exit_time;
    return steps;
  endfunction
endclass
