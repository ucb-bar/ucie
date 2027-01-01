// Static settings of the Lanes. These registers are in PhyTest's address space,
// but here they only hold values. No PhyTest test runs.
class ucie_lane_seq extends ucie_sw_seq;
  // Driver on at full strength. The low bits are controlled by the delay line
  localparam uvm_reg_data_t DRIVER_ON      = 64'h3F_FFFF_0000_0000;
  localparam uvm_reg_data_t DELAY_BITS     = 64'h0000_0000_FFFF_FFFF;
  localparam uvm_reg_data_t SEL_CONTROLLER = 64'h1;

  // Data, Valid and Track, which the clock samples
  localparam int CLOCKED_LANES = 18;

  `uvm_object_utils(ucie_lane_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t tile;

    // Dividers can only be reset with the clocks stopped
    shut_clock();
    write_word("rxClkEn", 0);
    write_word("txDividerRst", 1);
    write_word("rxDividerRst", 1);
    write_word("txDividerRst", 0);
    write_word("rxDividerRst", 0);

    // Controller gets control of the Lanes before their drivers turn on,
    // since it keeps them off until training and PhyTest would drive the clock
    write_phytest("controllerSel", SEL_CONTROLLER,
      "controllerSel, gives the Lanes to the controller");

    // Delay line may only move while the clock is stopped
    for (int lane = 0; lane < TX_LANES; lane++) begin
      string word = $sformatf("txctl_%0d_tile", lane);
      read_word(word, tile);
      if (cfg.lane_skew_taps > 0 && lane < UCIE_LANES)
        tile = (64'd1 << $urandom_range(cfg.lane_skew_taps)) - 1;
      write_phytest(word, (tile & DELAY_BITS) | DRIVER_ON,
        "txctl tile, driver segments on, no other register drives them");
    end
    write_word("clkEn", 1);
    write_word("rxClkEn", 1);

    // Last clock Lane has no separate receiver. The termination isn't
    // written, since the controller sets it for each rate.
    for (int lane = 0; lane < TX_LANES - 1; lane++)
      write_phytest($sformatf("rxctl_%0d_vref", lane), cfg.vref_code,
        "rxctl vref, the only control of the receiver reference");
    if (cfg.tx_ui_delay > 0)
      for (int lane = 0; lane < CLOCKED_LANES; lane++)
        write_phytest($sformatf("txUiDelay_%0d", lane), cfg.tx_ui_delay,
          "txUiDelay, starts a gated clock ahead of the data");
    write_phytest("txDatapathRst", 1,
      "txDatapathRst, empties the queues after the switch");
    write_phytest("rxDatapathRst", 1,
      "rxDatapathRst, empties the queues after the switch");

    log.settings.push_back(
      $sformatf("receiver reference code %0d", cfg.vref_code));
    if (cfg.lane_skew_taps > 0)
      log.settings.push_back($sformatf(
        "data Lanes sent up to %0d taps late at random", cfg.lane_skew_taps));
  endtask
endclass
