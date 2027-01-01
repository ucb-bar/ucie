// One state of the remote's training. It runs until it completes or fails, and
// returns the next state
virtual class remote_state extends remote_activity;

  // Time limit of a state, from the registers of the testbench
  realtime residency_limit;

  protected bit has_failed;

  function new(string name = "");
    super.new(name);
  endfunction

  pure virtual task run(output training_state_e next);

  // Both roles stop immediately, and the TRAINERROR handshake follows
  protected function void fail(string reason);
    `uvm_info("remote_reports_failure", $sformatf("%s in %s", reason,
                                        status.state.name()), UVM_LOW)
    has_failed = 1;
  endfunction
endclass
