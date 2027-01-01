// Our Protocol Layer requests LinkReset or Disabled, and the remote grants it.
// Its PHY then waits for our side to leave first. "LinkReset or Disabled is
// propagated to RDI SM only if all the Adapter LSMs associated with it
// transition to LinkReset or Disabled", so FDI leaves first. Two dies that
// follow RDI would wait for each other
class adapter_led_exit_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 8;

  // Time after which the remote leaves without us, in percent of the timeout
  localparam int unsigned WAIT_PERCENT = 250;

  `uvm_object_utils(adapter_led_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("fdi_led_the_way_down");
    p_sequencer.partner.exit_wait_clocks = share(WAIT_PERCENT);
    repeat (ROUNDS) begin
      settle();
      ask_and_lead();
    end
    p_sequencer.partner.exit_wait_clocks = 0;
    settle();
  endtask

  local task ask_and_lead();
    watch_exit();
    ask_above($urandom_range(1) ? RequestDisabled : RequestLinkReset);
    wait (fdi_has_left);
    if (is_up(p_sequencer.rdi_sequencer.link.status))
      situation_log::note("fdi_led_the_way_down");
    wait (rdi_has_left);
    wait fork;
  endtask
endclass
