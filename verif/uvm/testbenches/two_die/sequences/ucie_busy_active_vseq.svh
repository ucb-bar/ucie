// Both Adapters have registers read over the sideband during the whole
// training, and words wait for FDI to become Active. The last answer of a die,
// the one for Active, therefore waits after completions in its sideband queue.
// RDI has to wait for this answer, and no word may be lost at either die.
class ucie_busy_active_vseq extends ucie_training_access_vseq;
  localparam int      TIMES  = 3;

  // Words that were sent have arrived after this time
  localparam realtime SETTLE = 1us;

  // Number of entries to Active of each die while an answer to a read was still
  // pending
  local int unsigned busy [NUM_DIES];

  `uvm_object_utils(ucie_busy_active_vseq)

  function new(string name = "");
    super.new(name);
    until_active = 1;
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    use_every_way();
    repeat (TIMES) begin
      if (links_up() && runs("reset"))   go_to_active(1);
      if (links_up() && runs("retrain")) go_to_active(0);
    end
    foreach (busy[i]) begin
      `uvm_info("busy_active", $sformatf(
        "RDI of %s went to Active %0d times with a read still pending",
        ucie_env_cfg::die_name(i), busy[i]), UVM_LOW)
      if (busy[i] == 0)
        `uvm_error("busy_case", {"expected reads of ",
          ucie_env_cfg::die_name(i), " up to Active, actual none"})
    end
    if (links_up()) send_traffic();
    for (int die = 0; die < NUM_DIES; die++)
      start_on(die, ucie_no_errors_seq::type_id::create("no_errors"));
  endtask

  local task go_to_active(bit from_reset);
    int unsigned gap [NUM_DIES];
    int          asks = $urandom_range(NUM_DIES - 1);
    if (from_reset) hold_in_reset();
    foreach (gap[i]) gap[i] = on_the_way(i);
    fork
      begin
        if (from_reset) train_links(1);
        else fork
          serve_retrain(0, ucie_retrain_seq::type_id::create("redo"),
                        asks == 0);
          serve_retrain(1, ucie_retrain_seq::type_id::create("redo"),
                        asks == 1);
        join
        tell("the training");
      end
      begin
        read_all_along(from_reset ? FdiStateReset : FdiStateRetrain, from_reset);
        tell("the reads");
      end
      look_at_entry(0);
      look_at_entry(1);
      begin
        if (from_reset) wait_for_training();
        else wait_until_down();
        early_traffic();
        tell("the traffic");
      end
    join
    void'(check_link_up("after a training with reads all along"));
    #(SETTLE);
    foreach (gap[i])
      if (on_the_way(i) != gap[i])
        `uvm_error("busy_words", $sformatf(
          "expected every word of %s to arrive, %0d did not",
          ucie_env_cfg::die_name(i), int'(on_the_way(i) - gap[i])))
  endtask

  local function void tell(string part);
    `uvm_info("busy_active", {part, " is over"}, UVM_LOW)
  endfunction

  // Clock may still be parked here, so its check isn't changed
  local task early_traffic();
    fork begin
      fork
        traffic_both_ways();
        begin
          #(cfg.train_limit + cfg.traffic_limit);
          `uvm_error("busy_traffic", "early traffic did not finish in time")
        end
      join_any
      disable fork;
    end join
  endtask

  // Software resets the controller first, which would drop the words
  local task wait_for_training();
    int unsigned earlier [NUM_DIES];
    foreach (earlier[i]) earlier[i] = cfg.log[i].visits(LtsmStateParam);
    wait_for_visits(LtsmStateParam, earlier);
  endtask

  local task wait_until_down();
    realtime start = $realtime;
    while ((rdi_state(0) == FdiStateActive || rdi_state(1) == FdiStateActive) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
  endtask

  local task look_at_entry(int die);
    realtime start = $realtime;
    wait_until_down();
    while (rdi_state(die) != FdiStateActive &&
           $realtime - start < cfg.train_limit) #(1ns);
    if (rdi_state(die) == FdiStateActive && p_sequencer.m_reg_checker[die].is_busy())
      busy[die]++;
  endtask

  // Returns the number of words sent by one die's engine and not received by
  // the other
  local function int unsigned on_the_way(int die);
    return p_sequencer.m_word_agent[die].word_vif.given -
           p_sequencer.m_word_agent[NUM_DIES - 1 - die].word_vif.got;
  endfunction
endclass
