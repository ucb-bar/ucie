// Takes RDI into Reset and into Retrain repeatedly. The PHY loses every other
// link before it is back in Active, so FDI has to follow RDI down and the next
// training has to start again
class adapter_failed_training_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 24;
  localparam int unsigned PAUSE_MOST = 400;

  // Limit for the rounds until links were lost in both states
  localparam int unsigned EXTRA_MOST = 60;

  phy_pin_coverage phy_pins;

  `uvm_object_utils(adapter_failed_training_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) leave_active($urandom_range(3) != 0);
    repeat (EXTRA_MOST)
      if (phy_pins.links_lost_in_reset == 0) leave_active(0);
      else if (phy_pins.links_lost_in_retrain == 0) leave_active(1);
    settle();
  endtask

  local task leave_active(bit by_retrain);
    state_status_e reached;
    request_state(RequestActive, reached);
    #($urandom_range(PAUSE_MOST) * 1ns);
    if ($urandom_range(1)) exchange_words();
    if (by_retrain) retrain();
    else take_link_down();
  endtask

  // Link may have gone down since, and then no link is left to retrain
  local task retrain();
    if (!layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status)) return;
    command_phy(StatusRetrain);
  endtask
endclass
