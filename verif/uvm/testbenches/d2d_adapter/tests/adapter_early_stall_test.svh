// The remote requests more time with a Stall, well before the Adapter would
// time out
class adapter_early_stall_test extends adapter_last_stall_test;
  localparam int unsigned LEAD_LEAST = 10;
  localparam int unsigned LEAD_MOST = 40;

  `uvm_component_utils(adapter_early_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_last_stall_sequence stimulus;
    if (!$cast(stimulus, super.create_sequence()))
      `uvm_fatal("cast", "expected the sequence of the last Stall")
    stimulus.lead_least = LEAD_LEAST;
    stimulus.lead_most = LEAD_MOST;
    stimulus.scene = "early_stall_";
    return stimulus;
  endfunction
endclass
