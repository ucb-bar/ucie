// Puts one die's controller into reset, which ends its link. After an earlier
// sweep the clock can be whole periods off the data. This only has an effect
// once the clock may park, and a controller reset doesn't correct it.
class ucie_hold_reset_seq extends ucie_sw_seq;
  // Clock position for the next training, in taps along the phase line of
  // the lowest rate, or unchanged if negative
  int start_phase = -1;

  `uvm_object_utils(ucie_hold_reset_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    phase_line line = phase_line::at_rate(Rate4);
    log.note_reset();
    write_word("ucieControllerRst", 1);
    if (start_phase >= 0)
      place_clock(line.coarse(start_phase), line.taps(start_phase),
                  log.edge_sel);
    else if (cfg.restart_dividers) restart_dividers();
  endtask
endclass
