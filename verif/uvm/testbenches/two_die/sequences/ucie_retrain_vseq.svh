// Alternates traffic and a retrain, requested by the software of either die. A
// die with a longer postamble enters the retrain later than its remote, whose
// first request has then already arrived.
//
// In the part "held" the Protocol Layer of one die delays the opening of its
// receiver, for longer than RDI needs for the whole retrain. An Adapter may
// only answer the request for Active once that receiver is open. FDI therefore
// has to stay in Retrain on both dies for this time, while RDI is back in
// Active and software still waits for the end of the retrain.
class ucie_retrain_vseq extends ucie_link_vseq;
  localparam int      ROUNDS      = 3;
  localparam int      MAX_REST_NS = 1000;
  localparam realtime LOOK_TIME   = 1ns;

  // Long enough for an unrequested retrain to begin
  localparam realtime QUIET_TIME = 3us;

  `uvm_object_utils(ucie_retrain_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task traffic_both_ways();
    super.traffic_both_ways();
    foreach (p_sequencer.m_clk_checker[i]) p_sequencer.m_clk_checker[i].watch(0);
    for (int round_index = 0; round_index < ROUNDS * NUM_DIES && links_up(); round_index++) begin
      int unsigned earlier [NUM_DIES];
      foreach (earlier[i]) earlier[i] = cfg.log[i].visits(LtsmStatePhyRetrain);
      #($urandom_range(MAX_REST_NS) * 1ns);
      retrain(round_index % NUM_DIES);
      if (!links_up()) return;

      // Unrequested retrain has no server, so the traffic would only stop.
      // The first round of each die checks for one before its traffic.
      if (round_index < NUM_DIES) begin
        #(QUIET_TIME);
        check_one_retrain(earlier);
      end
      super.traffic_both_ways();
      check_one_retrain(earlier);
    end
  endtask

  // One request by either software causes one retrain on both dies, and the
  // traffic after it causes no other one
  local function void check_one_retrain(int unsigned earlier [NUM_DIES]);
    foreach (earlier[i])
      if (cfg.log[i].visits(LtsmStatePhyRetrain) != earlier[i] + 1)
        `uvm_error("retrain_once", $sformatf(
          "expected one retrain of %s for one request, actual %0d",
          ucie_env_cfg::die_name(i),
          cfg.log[i].visits(LtsmStatePhyRetrain) - earlier[i]))
  endfunction

  local task retrain(int asks);
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
      if (cfg.wants_only("held")) hold_back($urandom_range(NUM_DIES - 1));
    join
  endtask

  local task hold_back(int die);
    virtual fdi_if fdi_vif = p_sequencer.m_fdi_monitor[die].fdi_vif;
    realtime       start   = $realtime;
    int unsigned   moves [NUM_DIES], reads [NUM_DIES];
    fdi_vif.close_in_retrain = 1;
    while (!fdi_vif.keeps_closed && $realtime - start < cfg.train_limit)
      #(LOOK_TIME);
    start = $realtime;
    while (!(rdi_state(0) == FdiStateActive && rdi_state(1) == FdiStateActive) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    check_held();
    foreach (moves[i]) begin
      moves[i] = p_sequencer.m_fdi_monitor[i].fdi_vif.moves;
      reads[i] = p_sequencer.m_status_checker[i].reads_fdi_only;
    end

    // Waits as long again as RDI took for its part
    #($realtime - start);
    foreach (moves[i]) begin
      if (p_sequencer.m_fdi_monitor[i].fdi_vif.moves != moves[i])
        `uvm_error("retrain_held_left", $sformatf(
          {"expected FDI of %s to stay in RETRAIN while a receiver is closed, ",
           "it moved %0d times and is in %s"}, ucie_env_cfg::die_name(i),
          p_sequencer.m_fdi_monitor[i].fdi_vif.moves - moves[i],
          p_sequencer.m_fdi_monitor[i].status.name()))
      if (p_sequencer.m_status_checker[i].reads_fdi_only == reads[i])
        `uvm_error("retrain_held_case",
                   "expected reads of the status with only FDI in RETRAIN")
    end
    fdi_vif.close_in_retrain = 0;
  endtask

  // Without this the pause doesn't test a held receiver
  local function void check_held();
    for (int i = 0; i < NUM_DIES; i++)
      if (rdi_state(i) != FdiStateActive ||
          p_sequencer.m_fdi_monitor[i].status != FdiStateRetrain)
        `uvm_error("retrain_held_case", $sformatf(
          "expected RDI in ACTIVE and FDI in RETRAIN, they are in %s and %s",
          rdi_state(i).name(), p_sequencer.m_fdi_monitor[i].status.name()))
  endfunction
endclass
