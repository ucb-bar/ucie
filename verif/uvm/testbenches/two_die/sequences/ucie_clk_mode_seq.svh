// Allows the forwarded clock to park between bursts. Each die requests this
// from its remote before training, since the clock mode is agreed there.
class ucie_clk_mode_seq extends ucie_sw_seq;
  `uvm_object_utils(ucie_clk_mode_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    if (clock_is_gated()) begin
      write_field("remote_rx_terminated", "remote_rx_postamble_words",
                  cfg.postamble_words[log.die_index]);
      log.settings.push_back($sformatf(
        "gated clock, %0d words of postamble",
        cfg.postamble_words[log.die_index]));
    end
    if (cfg.clock_of(NUM_DIES - 1 - log.die_index) == ClkModeRunning) return;

    // Capability only shows the value of the part's register
    write_field("part_cap_rsvd_2_0", "part_rx_clock_mode", 0);
    write_field("phy_cap_rsvd_2_0", "rx_clk_mode_sel", 0);
  endtask
endclass
