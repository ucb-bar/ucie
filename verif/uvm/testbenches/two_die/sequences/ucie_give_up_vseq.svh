// Software of one die aborts a training. Both dies have to end in TRAINERROR,
// and the next training brings the link up.
class ucie_give_up_vseq extends ucie_link_vseq;
  localparam ltsm_state_e STATES [] = '{
    LtsmStateParam, LtsmStateRepairClk, LtsmStateRepairMb, LtsmStateValVref, LtsmStateDataVref,
    LtsmStateTxSelfCal,
    LtsmStateRxClkCal, LtsmStateDataTrainCenter1, LtsmStateRxDeskew};
  localparam int      SOME_WORDS = 64;
  localparam realtime LOOK_TIME  = 10ns;
  localparam realtime ERROR_TIME = 12us;

  // Latest time of the abort after the start of a state. An abort anywhere
  // within a test needs more than the short handshakes.
  int max_in_ns = 300;

  // Number of aborts in a single state, for a delay that is longer than the
  // other states last
  localparam int ROUNDS_IN_ONE = 4;

  `uvm_object_utils(ucie_give_up_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    ltsm_state_e todo [$] = STATES;
    string       only;
    num_words = SOME_WORDS;
    void'($value$plusargs("GIVE_UP_NS=%d", max_in_ns));
    if ($value$plusargs("GIVE_UP_IN=%s", only)) begin
      ltsm_state_e state = state.first();
      while (step_name(state) != only && state != state.last())
        state = state.next();
      if (step_name(state) != only)
        `uvm_fatal("broken_case", {"no state named ", only})
      todo = {};
      repeat (ROUNDS_IN_ONE) todo.push_back(state);
    end
    fork
      start_memories();
    join_none
    bring_up_and_check();
    foreach (todo[i]) begin
      if (!links_up()) return;
      give_up_in(todo[i], $urandom_range(NUM_DIES - 1));
      #(ERROR_TIME);
      hold_in_reset();
      train_links(1);
      check_rate();
    end
    if (links_up()) send_traffic();
  endtask

  local task wait_for_pattern(int die, ltsm_state_e state);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    int unsigned    earlier  = link_vif.sent_groups;
    while (link_vif.sent_groups == earlier && cfg.log[die].state() == state)
      #(LOOK_TIME);
  endtask

  local task give_up_in(ltsm_state_e state, int die);
    string description = $sformatf("software of %s giving up in %s",
                            ucie_env_cfg::die_name(die), state.name());
    `uvm_info("give_up_time", description, UVM_LOW)
    hold_in_reset();
    fork
      train_in_vain(description);
      begin
        while (cfg.log[die].state() != state) #(LOOK_TIME);

        // With a trainer that runs separate tests, waits for one of them
        while ($test$plusargs("GIVE_UP_IN_OWN") != 0 &&
               !cfg.debug_test[die].runs && cfg.log[die].state() == state)
          #(LOOK_TIME);
        if ($test$plusargs("GIVE_UP_IN_PATTERN")) wait_for_pattern(die, state);
        #($urandom_range(max_in_ns) * 1ns);
        start_on(die, ucie_give_up_seq::type_id::create("give_up"));
      end
    join
  endtask
endclass
