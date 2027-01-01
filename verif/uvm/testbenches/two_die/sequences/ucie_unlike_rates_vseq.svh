// Software of each die only sets that die's own highest rate. One die can
// run faster than the run's rate, each die in turn, and the link has to come up
// at the lower rate without further settings.
class ucie_unlike_rates_vseq extends ucie_link_vseq;
  localparam int SOME_WORDS = 64;

  local int faster;

  `uvm_object_utils(ucie_unlike_rates_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    num_words = SOME_WORDS;
    faster    = $urandom_range(NUM_DIES - 1);
    if (cfg.rate == Rate32)
      `uvm_fatal("unlike_rates", "no die can run faster than 32 GT/s")
    fork
      start_memories();
    join_none
    bring_up_and_check();
    repeat (NUM_DIES) begin
      if (!links_up()) return;
      send_traffic();
      fork
        serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), 1);
        serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), 0);
      join
      check_rate();
      if (!links_up()) return;
      send_traffic();
      hold_in_reset();
      faster = NUM_DIES - 1 - faster;
      train_links(1);
      check_rate();
    end
    if (links_up()) send_traffic();
  endtask

  protected virtual task train_links(bit again);
    ucie_trainer_seq trainers [NUM_DIES];
    foreach (trainers[i]) begin
      trainers[i] = ucie_trainer_seq::type_id::create(
      $sformatf("trainers[%0d]", i));
      trainers[i].target_rate = cfg.rate;
    end
    trainers[faster].has_more = 1;
    trainers[faster].max_rate =
      rate_e'($urandom_range(int'(Rate32), int'(cfg.rate) + 1));
    `uvm_info("unlike_rates", $sformatf(
      "%s can run at %0d GT/s, its remote at %0d",
      ucie_env_cfg::die_name(faster), rate_gts(trainers[faster].max_rate),
      rate_gts(cfg.rate)), UVM_LOW)
    run_trainers(trainers, !again);
  endtask
endclass
