// Remote advertises parameters that can't resolve, and the PHY takes the
// link down in the clocks around the end of the exchange
class register_failure_at_exit_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 40;

  // From the new link to the request of the PHY to leave it, about as long as
  // the exchange takes
  localparam int unsigned LEAD_MOST = 12;
  localparam int unsigned QUICK_EXIT = 2;
  localparam int unsigned USUAL_EXIT = 40;

  `uvm_object_utils(register_failure_at_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      word_t every_bit = '1;
      take_link_down();

      // Only an error that software has cleared before is logged again
      access(1, model.uncorrectable_status.get_address(), every_bit);
      fork
        settle();
        fail_at_exit();
      join
    end
  endtask

  local task fail_at_exit();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    adapter_capabilities_s good = p_sequencer.partner.capabilities;
    p_sequencer.partner.capabilities.raw_format = 0;
    phy.transition_delay.set_range(0, QUICK_EXIT);
    wait (rdi.status === StatusActive);
    wait_clocks($urandom_range(LEAD_MOST));
    if (rdi.status === StatusActive) command_phy(StatusLinkError);
    wait (is_link_down(rdi.status));
    p_sequencer.partner.capabilities = good;
    phy.transition_delay.set_range(0, USUAL_EXIT);
  endtask
endclass
