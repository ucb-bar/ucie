// Base of all software sequences for one die. They access the die only through
// the register port.
class ucie_sw_seq extends uvm_sequence;
  localparam int BUSY_POLLS = 65536;

  ucie_env_cfg   cfg;
  ucie_reg_block regs;
  train_log      log;

  `uvm_object_utils(ucie_sw_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  // Runs a step of the same die on the same sequencer
  task run_step(ucie_sw_seq step);
    step.cfg  = cfg;
    step.regs = regs;
    step.log  = log;
    step.start(get_sequencer(), this);
  endtask

  task read_word(string word, output uvm_reg_data_t value);
    uvm_status_e status;
    regs.word(word).read(status, value, UVM_FRONTDOOR, .parent(this));
    if (status != UVM_IS_OK)
      `uvm_error("sw_read_own", $sformatf("read of %s was refused", word))
  endtask

  task write_word(string word, uvm_reg_data_t value);
    uvm_status_e status;
    if (cfg.sw_rest_ns[log.die_index] > 0 && log.state() != LtsmStateReset)
      #($urandom_range(cfg.sw_rest_ns[log.die_index]) * 1ns);
    regs.word(word).write(status, value, UVM_FRONTDOOR, .parent(this));
    if (status != UVM_IS_OK)
      `uvm_error("sw_write", $sformatf("write of %s was refused", word))
  endtask

  task read_field(string word, string field, output uvm_reg_data_t value);
    uvm_reg_data_t whole;
    read_word(word, whole);
    value = regs.word(word).extract(whole, field);
  endtask

  // Changes one field and preserves the rest of the word
  task write_field(string word, string field, uvm_reg_data_t value);
    uvm_reg_data_t whole;
    read_word(word, whole);
    write_word(word, regs.word(word).insert(whole, field, value));
  endtask

  // Writes one field with every other bit zero, for commands
  task pulse_field(string word, string field, uvm_reg_data_t value = 1);
    write_word(word, regs.word(word).insert('0, field, value));
  endtask

  function uvm_reg_data_t field_of(
    uvm_reg_data_t whole, string word, string field
  );
    return regs.word(word).extract(whole, field);
  endfunction

  // PhyTest's address space is only used for static settings that no other
  // register has, and the report lists each one with its reason
  task write_phytest(string word, uvm_reg_data_t value, string write_reason);
    log.note_phytest(write_reason, regs.word(word).get_offset());
    write_word(word, value);
  endtask

  static function uvm_reg_data_t thermometer(int unsigned taps);
    return taps >= GLOBAL_TAPS ? '1 : (64'd1 << taps) - 1;
  endfunction

  task wait_clock_change();
    uvm_reg_data_t busy = 1;
    for (int i = 0; i < BUSY_POLLS && busy != 0; i++)
      read_word("clkCfgBusy", busy);
    if (busy != 0)
      `uvm_error("clk_busy", "a clock change never finished")
  endtask

  // Gate closes with a delay. A divider reset before that would leave the
  // Lanes one UI apart.
  task shut_clock();
    uvm_reg_data_t dwell;
    write_word("clkEn", 0);
    read_word("clkCfgGateDwell", dwell);
    for (int i = 0; i < dwell; i++) read_word("clkCfgGateDwell", dwell);
  endtask

  // Restores the alignment of the clock and the data, whatever state the gate
  // was in
  task restart_dividers();
    shut_clock();
    write_word("txDividerRst", 1);
    write_word("txDividerRst", 0);
    write_word("clkEn", 1);
  endtask

  // Returns whether the clock that this die sends may park
  protected function bit clock_is_gated();
    return cfg.clock_of(log.die_index) == ClkModeGated;
  endfunction

  // Gate that opens at another phase can start on another pulse, and the
  // shift against the data would remain. The dividers of a gated clock are
  // therefore restarted. The edge select is written first, so that the gate
  // never opens with only one of the two moved.
  task place_clock(
    int unsigned coarse, int unsigned taps, bit edge_sel
  );
    if (!clock_is_gated()) begin
      set_clock_phase(taps);
      return;
    end
    shut_clock();
    write_word("clkGateEdgeSel", edge_sel);

    // Clock block only applies the select together with a new phase
    if (edge_sel != log.edge_sel && taps == log.phase_taps &&
        coarse == log.coarse_phase)
      set_clock_phase(taps ^ 1);
    log.edge_sel = edge_sel;
    set_coarse_phase(coarse);
    set_clock_phase(taps);
    restart_dividers();
  endtask

  task set_coarse_phase(int unsigned code);
    if (code == log.coarse_phase) return;
    write_word("txClkPhase", code);
    log.coarse_phase = code;
    wait_clock_change();
  endtask

  task set_clock_phase(int unsigned taps);
    log.start_clock_move();
    write_word("clkPhaseSel", thermometer(taps));
    log.phase_taps = taps;
    wait_clock_change();
    log.end_clock_move();
  endtask
endclass
