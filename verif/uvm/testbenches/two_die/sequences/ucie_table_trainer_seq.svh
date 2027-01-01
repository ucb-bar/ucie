// Trains with a clock phase found earlier. The rate table moves the clock there
// together with the rate, so software needs no sweep.
class ucie_table_trainer_seq extends ucie_trainer_seq;
  `uvm_object_utils(ucie_table_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task configure();
    uvm_reg_data_t word;
    rate_row_t     rate_row;
    super.configure();
    for (int rate_index = Rate4; rate_index <= Rate32; rate_index++) begin
      read_word($sformatf("rateCfg_%0d", rate_index), word);
      rate_row          = rate_row_t'(word);
      rate_row.taps     = rate_index == cfg.rate ? log.phase_taps : cfg.init_phase_taps;
      rate_row.edge_sel = rate_index == cfg.rate ? cfg.table_edge_sel : cfg.clk_edge_sel;
      write_word($sformatf("rateCfg_%0d", rate_index), rate_row);
    end
    write_word("clkPhaseFromTable", 1);
    log.settings.push_back($sformatf(
      "phase from the rate table, %0d taps and edge select %b at %0d GT/s",
      log.phase_taps, cfg.table_edge_sel, rate_gts(cfg.rate)));
    log.edge_sel = cfg.table_edge_sel;
  endtask
endclass
