// Software uses the mailbox around the time at which the Adapter raises
// lp_linkerror, with RDI still in Active for a while. An access from before may
// still get its answer, and none that begins later leaves the die. Software
// reads the result of each one
class register_error_request_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 10;
  localparam int unsigned LEAD_MOST = 60;
  localparam int unsigned LATER_MOST = 60;
  localparam int unsigned BEFORE_PERCENT = 40;

  // Set by the test
  virtual rdi_if rdi_vif;

  `uvm_object_utils(register_error_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    for (int i = 0; i < ROUNDS && !mailbox_is_stuck; i++) begin
      settle();
      if (happens(BEFORE_PERCENT)) fail_beside_access();
      else access_in_error();
      settle();
      if (!mailbox_is_stuck) use_mailbox(1, 1);
    end
    settle();
  endtask

  local task fail_beside_access();
    fork
      use_mailbox(1, 1);
      begin
        @triggered;
        wait_clocks($urandom_range(LEAD_MOST));
        raise_link_error();
      end
    join
  endtask

  local task access_in_error();
    fork
      raise_link_error();
      begin
        do @(rdi_vif.monitor_cb);
        while (rdi_vif.monitor_cb.pins.lp_linkerror !== 1);
        wait_clocks($urandom_range(LATER_MOST));
        use_mailbox(1, 1);
      end
    join
  endtask
endclass
