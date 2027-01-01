// Starts the PLLs and fills the rate table, so that the die can change its rate
// without software during training
class ucie_clock_seq extends ucie_sw_seq;
  // PLL counts as settled once its code stays within this many steps for this
  // many groups of reads. It has no lock output.
  localparam int LOCK_SPREAD = 8;
  localparam int LOCK_READS  = 16;
  localparam int LOCK_GROUPS = 48;
  localparam int LOCK_LIMIT  = 2048;
  localparam int CODE_TOP    = 143;

  `uvm_object_utils(ucie_clock_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  static function rate_setup_t setup_of(rate_e rate);
    case (rate)
      Rate4:  return '{MainClkPll8, 2'd2, 2'b10};
      Rate8:  return '{MainClkPll8, 2'd1, 2'b10};
      Rate12: return '{MainClkPll12, 2'd1, 2'b11};
      Rate16: return '{MainClkPll8, 2'd0, 2'b10};
      Rate24: return '{MainClkPll12, 2'd0, 2'b11};
      default: return '{MainClkPll8X2, 2'd0, 2'b10};
    endcase
  endfunction

  task body();
    phase_line   line = phase_line::at_rate(Rate4);
    rate_setup_t setup;
    bit          needs_pll12;

    // Link that fails at its rate steps down, and 24 and 12 GT/s need PLL12
    needs_pll12 = cfg.rate >= Rate12;
    write_word("clkGateEdgeSel", cfg.clk_edge_sel);
    log.edge_sel = cfg.clk_edge_sel;
    set_coarse_phase(line.coarse(cfg.init_phase_taps));
    set_clock_phase(line.taps(cfg.init_phase_taps));
    for (int rate_index = Rate4; rate_index <= Rate32; rate_index++) begin
      setup = setup_of(rate_e'(rate_index));

      // Training starts on PLL8. A PLL that is selected later has to have
      // settled by then
      if (needs_pll12) setup.pll_en |= 2'b01;
      write_word($sformatf("rateCfg_%0d", rate_index),
                 {setup.main_clk, setup.log2_div, setup.pll_en});
    end
    write_word("freqSelAutoEn", 1);
    wait_clock_change();
    wait_settled("pll8CodeInt");
    if (needs_pll12) wait_settled("pll12CodeInt");
  endtask

  local task wait_settled(string code_word);
    uvm_reg_data_t code, low, high;
    int      groups = 0;
    realtime start  = $realtime;
    for (int i = 0; i < LOCK_LIMIT && groups < LOCK_GROUPS; i++) begin
      if (groups == 0) begin
        low  = '1;
        high = 0;
      end
      repeat (LOCK_READS) begin
        read_word(code_word, code);
        if (code < low) low = code;
        if (code > high) high = code;
      end
      groups = (high - low <= LOCK_SPREAD && low > 0 && high < CODE_TOP) ?
               groups + 1 : 0;
    end
    if (groups < LOCK_GROUPS)
      `uvm_error("pll_lock", $sformatf(
        "%s never settled, last range %0d to %0d", code_word, low, high))
    log.settings.push_back($sformatf(
      "%s settled at %0d to %0d in %0.2f us", code_word, low, high,
      ($realtime - start) / 1us));
  endtask
endclass
