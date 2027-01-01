// The PHY stalls without a state change while both dies agree on the remote's
// exit
class adapter_stalled_exit_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_stalled_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_stalled_exit_sequence steps =
        adapter_stalled_exit_sequence::type_id::create("steps");
    steps.shows_scenes = 1;
    steps.keeps_step =
        cfg.data_clocks.keeps_step(cfg.data_clocks.transmit_period);
    return steps;
  endfunction
endclass
