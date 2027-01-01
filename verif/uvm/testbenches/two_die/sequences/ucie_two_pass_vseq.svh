// Finds the clock phase with a free-running clock, then trains again from reset
// with a clock that may park. The mode is agreed once, when training starts, so
// it can't change later.
class ucie_two_pass_vseq extends ucie_gated_vseq;
  `uvm_object_utils(ucie_two_pass_vseq)

  function new(string name = "");
    super.new(name);

    // Retrain would sweep the phase
    do_retrain = 0;
  endfunction

  virtual task bring_up();
    cfg.clk_mode = ClkModeRunning;
    super.bring_up();
    cfg.clk_mode = ClkModeGated;
    if (!links_up()) return;
    check_rate();
    `uvm_info("two_pass", $sformatf(
      "up with the clock running, die A at %0d taps and die B at %0d",
      cfg.log[0].phase_taps, cfg.log[1].phase_taps), UVM_LOW)
    hold_in_reset();
    foreach (p_sequencer.register_sequencer[i]) begin
      automatic int die = i;
      fork
        train_from_table(die);
      join_none
    end
    wait fork;
  endtask

  local task train_from_table(int die);
    ucie_clk_mode_seq      clk_mode;
    ucie_table_trainer_seq trainer;
    clk_mode            = ucie_clk_mode_seq::type_id::create("clk_mode");
    trainer             = ucie_table_trainer_seq::type_id::create("trainer");
    trainer.target_rate = cfg.rate;
    start_on(die, clk_mode);
    start_on(die, trainer);
  endtask
endclass
