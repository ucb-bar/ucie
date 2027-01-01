// Trains the link, reads the state record of both dies, and reads it again
// after a link reset and after a domain reset
class ucie_state_log_vseq extends ucie_link_vseq;
  `uvm_object_utils(ucie_state_log_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    bring_up_and_check();
    if (cfg.cut_valid && links_up())
      `uvm_error("link_up", "the link came up without its Valid wire")
    if (!links_up() && !cfg.cut_valid) return;
    check_records();

    // Reset cleared all settings, so the link starts from power up, with
    // Valid
    mend_valid();
    bring_up_and_check();
    void'(check_link_up("after a reset of everything"));
  endtask

  local function void mend_valid();
    if (!cfg.cut_valid) return;
    cfg.cut_valid = 0;
    cfg.link_cfg[0].link_vif.cut(0);
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endfunction

  local task check_records();
    ucie_state_log_seq       seqs [NUM_DIES];
    ucie_state_log_clear_seq cleared;
    foreach (seqs[i]) begin
      seqs[i] = ucie_state_log_seq::type_id::create(
      $sformatf("seqs[%0d]", i));
      run_on(i, seqs[i]);
    end
    fork
      cfg.clock_vif[0].apply_reset();
      cfg.clock_vif[1].apply_reset();
    join
    foreach (seqs[i]) begin
      cleared     = ucie_state_log_clear_seq::type_id::create("cleared");
      cleared.had = seqs[i].states;
      run_on(i, cleared);
    end
  endtask

  local task run_on(int die, ucie_sw_seq seq);
    seq.cfg  = cfg;
    seq.regs = p_sequencer.regs[die];
    seq.log  = cfg.log[die];
    seq.start(p_sequencer.register_sequencer[die]);
  endtask
endclass
