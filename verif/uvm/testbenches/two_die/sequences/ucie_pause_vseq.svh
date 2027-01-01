// Software stops the training in MBINIT.PARAM or in MBTRAIN.VALVREF. The die
// has to wait there without a timeout until its Resume bit rises or the remote
// continues. Either both dies pause together, so that neither continues without
// a resume, or only one does, which then has to follow its remote immediately.
class ucie_pause_vseq extends ucie_link_vseq;
  localparam logic [2:0] NO_PAUSE   = 3'b000;
  localparam logic [2:0] IN_MBINIT  = 3'b001;
  localparam logic [2:0] IN_MBTRAIN = 3'b010;

  // Cycles of the 800 MHz clock that replace the 8 ms of the spec, and a pause
  // that is longer than the maximum timeout
  localparam int      WAIT_CYCLES = 16000;
  localparam realtime PAUSE_TIME  = 2 * WAIT_CYCLES * CYCLE;
  localparam realtime LOOK_TIME   = 5ns;
  localparam realtime TO_PAUSE    = 200us;

  // Dies' last messages before the pause may still be in flight
  localparam realtime SETTLE     = 1us;
  localparam int      SOME_WORDS = 64;

  `uvm_object_utils(ucie_pause_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words = SOME_WORDS;
    for (int i = 0; i < NUM_DIES; i++) shorten_waits(i);
    cfg.state_time = WAIT_CYCLES * CYCLE;
    for (int die = 0; die < NUM_DIES; die++) begin
      if (links_up() && runs("mbinit"))  pause_both(IN_MBINIT, die);
      if (links_up() && runs("mbtrain")) pause_both(IN_MBTRAIN, die);
      if (links_up() && runs("alone"))   pause_one(IN_MBINIT, die);
      if (links_up() && runs("alone"))   pause_one(IN_MBTRAIN, die);
    end
  endtask

  local task shorten_waits(int die);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    seq.cycles = WAIT_CYCLES;
    start_on(die, seq);
  endtask

  local task ask_for(int die, logic [2:0] place, bit resume);
    ucie_pause_seq seq = ucie_pause_seq::type_id::create("seq");
    seq.place  = place;
    seq.resume = resume;
    start_on(die, seq);
  endtask

  local static function string next_message(logic [2:0] place);
    return place == IN_MBINIT ? "MBINIT.CAL Done req" :
                                "MBTRAIN.VALVREF end req";
  endfunction

  local static function ltsm_state_e state_of(logic [2:0] place);
    return place == IN_MBINIT ? LtsmStateParam : LtsmStateValVref;
  endfunction

  // Only the die named here gets the resume, and its remote has to follow
  local task pause_both(logic [2:0] place, int resumes);
    string description = $sformatf("%s, %s resumes", state_of(place).name(),
                            ucie_env_cfg::die_name(resumes));
    `uvm_info("training_pause", {"both dies in ", description}, UVM_LOW)
    hold_in_reset();
    for (int i = 0; i < NUM_DIES; i++) ask_for(i, place, 0);
    fork
      train_links(1);
      begin
        realtime start = $realtime;
        while (!both_in(state_of(place), start) &&
               $realtime - start < TO_PAUSE) #(LOOK_TIME);
        #(SETTLE);
        hold_pause(place, description, start);
        ask_for(resumes, place, 1);
      end
    join
    finish(description);
  endtask

  local task hold_pause(logic [2:0] place, string description, realtime start);
    realtime paused = $realtime;
    bit      broken;
    if (!both_in(state_of(place), start))
      `uvm_error("pause_case", {"the training never got to ", description})
    while ($realtime - paused < PAUSE_TIME && !broken) begin
      #(LOOK_TIME);
      foreach (cfg.log[i])
        if (!broken && (cfg.log[i].sent_since(next_message(place), start) ||
                        cfg.log[i].state() != state_of(place))) begin
          broken = 1;
          `uvm_error("pause_broken", $sformatf(
            "expected %s to wait %0.1f us with %s, it is in %s after %0.3f us",
            ucie_env_cfg::die_name(i), PAUSE_TIME / 1us, description,
            cfg.log[i].state().name(), ($realtime - paused) / 1us))
        end
    end
  endtask

  local function bit both_in(ltsm_state_e state, realtime start);
    foreach (cfg.log[i])
      if (cfg.log[i].state() != state) return 0;
    return 1;
  endfunction

  local task pause_one(logic [2:0] place, int die);
    string description = $sformatf("%s of %s only", state_of(place).name(),
                            ucie_env_cfg::die_name(die));
    `uvm_info("training_pause", description, UVM_LOW)
    hold_in_reset();
    ask_for(die, place, 0);
    ask_for(NUM_DIES - 1 - die, NO_PAUSE, 0);
    train_links(1);
    finish(description);
  endtask

  local task finish(string description);
    check_rate();
    if (check_link_up({"after a pause in ", description})) send_traffic();
    for (int i = 0; i < NUM_DIES; i++) ask_for(i, NO_PAUSE, 0);
  endtask
endclass
