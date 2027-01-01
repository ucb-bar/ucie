// Traffic, a retrain that leads into a second one, and traffic again
class ucie_changed_retrain_vseq extends ucie_link_vseq;
  `uvm_object_utils(ucie_changed_retrain_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task traffic_both_ways();
    int unsigned retrains [NUM_DIES];
    super.traffic_both_ways();
    foreach (p_sequencer.m_clk_checker[i]) p_sequencer.m_clk_checker[i].watch(0);
    foreach (retrains[i]) retrains[i] = cfg.log[i].visits(LtsmStatePhyRetrain);
    fork
      serve_retrain(0, ucie_changed_retrain_seq::type_id::create("redo"), 1);
      serve_retrain(1, ucie_changed_retrain_seq::type_id::create("redo"), 0);
    join
    foreach (retrains[i]) check_retrains(i, retrains[i]);
    if (links_up()) super.traffic_both_ways();
  endtask

  local function void check_retrains(int die, int unsigned earlier);
    int unsigned done = cfg.log[die].visits(LtsmStatePhyRetrain) - earlier;
    if (done != 2)
      `uvm_error("retrain_count", $sformatf(
        "expected %s to retrain twice after the change, it did so %0d times",
        ucie_env_cfg::die_name(die), done))
  endfunction
endclass
