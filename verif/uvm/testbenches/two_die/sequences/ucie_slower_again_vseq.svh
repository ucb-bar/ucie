// Link ends in TRAINERROR or in a reset of both controllers, and comes up
// again at a lower rate. Then it returns to its first rate.
class ucie_slower_again_vseq extends ucie_step_down_vseq;
  localparam int      SOME_WORDS = 64;
  localparam realtime ERROR_TIME = 12us;

  `uvm_object_utils(ucie_slower_again_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    num_words = SOME_WORDS;
    fork
      start_memories();
    join_none
    cuts = 0;
    bring_up_and_check();
    for (int failed = 0; failed < 2 && links_up(); failed++) begin
      if (failed == 1) begin
        fail_retrain();
        #(ERROR_TIME);
      end
      come_up(1);
      if (links_up()) send_traffic();
      come_up(0);
    end
    if (links_up()) send_traffic();
  endtask

  local task come_up(bit slower);
    hold_in_reset();
    cuts = slower;
    train_links(1);
    check_rate();
  endtask

  // Software of one die gives up as soon as both have left Active
  local task fail_retrain();
    int      asks  = $urandom_range(NUM_DIES - 1);
    int      die   = $urandom_range(NUM_DIES - 1);
    realtime start = $realtime;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
      begin
        while (cfg.log[die].state() != LtsmStateTxSelfCal &&
               $realtime - start < cfg.train_limit) #(POLL);
        start_on(die, ucie_give_up_seq::type_id::create("give_up"));
        while (!both_failed() && $realtime - start < cfg.train_limit) #(POLL);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    check_both_failed("after a retrain given up");
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask
endclass
