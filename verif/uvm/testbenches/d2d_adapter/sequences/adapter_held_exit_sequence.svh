// Protocol Layer changes its request to an exit while the link trains. The
// remote may only receive this request on a trained link
class adapter_held_exit_sequence extends adapter_base_sequence;
  rand int unsigned rounds;
  constraint some_rounds_c { rounds inside {[4:8]}; }

  // From the first clock of the training to the last ones before Active
  localparam int unsigned DELAY_MOST = 700;

  // From pl_inband_pres of the PHY to Active there are only a few clocks
  localparam int unsigned PRESENT_PERCENT = 40;
  localparam int unsigned PRESENT_CLOCKS_MOST = 6;

  `uvm_object_utils(adapter_held_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (rounds) hold_exit($urandom_range(1) ? RequestLinkReset
                                                : RequestDisabled);
    settle();
  endtask

  // Link that went down only trains again after a request
  local task hold_exit(state_request_e goal);
    layer_link_status phy = p_sequencer.rdi_sequencer.link;
    state_status_e reached;
    fork
      begin
        state_status_e overtaken;
        request_state(RequestActive, overtaken);
      end
    join_none
    wait (phy.status == StatusReset && phy.is_training);
    if ($urandom_range(99) < PRESENT_PERCENT) begin
      wait (phy.is_present);
      #($urandom_range(PRESENT_CLOCKS_MOST) * 1ns);
    end else #($urandom_range(DELAY_MOST) * 1ns);
    request_state(goal, reached);
    `uvm_info("held_exit", $sformatf("%s led to %s", goal.name(),
                                     reached.name()), UVM_MEDIUM)
    wait fork;
  endtask
endclass
