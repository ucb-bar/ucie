// All software steps for one die, from reset to a link that is up
class ucie_die_bringup_seq extends ucie_sw_seq;
  ucie_trainer_seq trainer;

  `uvm_object_utils(ucie_die_bringup_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    ucie_clock_seq    clocks   = ucie_clock_seq::type_id::create("clocks");
    ucie_lane_seq     lanes    = ucie_lane_seq::type_id::create("lanes");
    ucie_clk_mode_seq clk_mode = ucie_clk_mode_seq::type_id::create("clk_mode");
    run_step(clocks);

    // Up to here all registers except those of the clock block stay in reset
    write_word("ucieRst", 0);
    run_step(ucie_reset_values_seq::type_id::create("reset_values"));
    run_step(ucie_link_control_seq::type_id::create("link_control"));
    run_step(ucie_timing_seq::type_id::create("timing"));
    run_step(clk_mode);
    run_step(lanes);
    run_step(trainer);
  endtask
endclass
