// Adapter raises lp_linkerror while the answer to a mailbox access is in
// flight, and the PHY leaves Active late. An answer that arrives before that is
// valid
class adapter_error_answer_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned ANSWER_DELAY_MOST = 30;

  // Clocks from the start of the answer in the remote to its last beat on RDI,
  // including the clock request
  localparam int unsigned WAY_OF_ANSWER = 10;

  // Set by the test
  virtual rdi_if rdi_vif;

  `uvm_object_utils(adapter_error_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("answer_after_link_error_raised");
    repeat (ROUNDS) begin
      settle();
      fail_beside_answer();
    end
    settle();
  endtask

  local task fail_beside_answer();
    int unsigned answer_delay = $urandom_range(ANSWER_DELAY_MOST);
    p_sequencer.remote_sequencer.cfg.access_delay.set_range(answer_delay, answer_delay);
    fork
      begin
        send_good_access();
        if (rdi_vif.monitor_cb.pins.lp_linkerror === 1 &&
            rdi_vif.monitor_cb.pins.pl_state_sts === StatusActive)
          situation_log::note("answer_after_link_error_raised");
      end
      begin
        do @(rdi_vif.monitor_cb);
        while (rdi_vif.monitor_cb.pins.lp_cfg_vld !== 1);
        repeat ($urandom_range(answer_delay + WAY_OF_ANSWER))
          @(posedge clock_reset_vif.clock);
        raise_link_error();
      end
    join
  endtask
endclass
