// Remote sends one or two Stalls before its response, as a remote behind a
// Retimer does, for each request of our Adapter
class rdi_stalled_answer_test extends rdi_held_answer_test;
  localparam int unsigned STALLS_MOST = 2;

  // Delay of the remote model is added to that of the test, and both must
  // end before the timeout
  localparam int unsigned PARTNER_DELAY_MOST = 100;

  `uvm_component_utils(rdi_stalled_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);

    // Enough to cover each request at least once
    rounds = 40;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_cfg.response_delay.set_range(0, PARTNER_DELAY_MOST);
  endfunction

  protected virtual task react(sideband_msg_e request);
    repeat ($urandom_range(STALLS_MOST, 1)) begin
      wait_within_timeout();
      stall(request);
    end
    wait_within_timeout();

    // Remote model would delay its PM refusal again
    if (sideband_message_table::get().asks_for_sleep(request)) begin
      partner.forget_requests();
      answer(request);
    end else partner.give_answers();
  endtask
endclass
