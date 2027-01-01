// Remote with long gaps between a header and its data. The gap must never
// combine two messages into one, in a training, a Retrain or in Active
class long_gap_test extends retrain_test;
  localparam int unsigned EarlyRemoteReqWrite = 12;

  `uvm_component_utils(long_gap_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.longest_header_gap = remote_choices::HEADER_GAP_MOST;
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EarlyRemoteReqWrite) env.remote.messages.write_register();
    #(forwarding_checker::LONGEST_TRANSFER);
  endtask
endclass
