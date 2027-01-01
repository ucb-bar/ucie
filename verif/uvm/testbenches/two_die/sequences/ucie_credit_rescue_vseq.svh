// Loses credits by repeated LinkErrors until traffic is blocked. With
// RESCUE_EVERY=n software restarts the credits before every n-th round. A run
// without it has to block within ROUNDS, and one with it has to complete all of
// them. The two runs together show that the restart keeps the traffic running.
// Neither depends on the round in which the credits run out.
class ucie_credit_rescue_vseq extends ucie_credit_end_vseq;
  // Die that didn't send the request loses its credits at these distances
  localparam int      NEAR_NS [] = '{20, 40, 60};
  localparam realtime FAR_OFF    = 2us;
  localparam int      ASKS       = 1;
  localparam int      ROUNDS     = 60;

  // Run with very few lost words doesn't test the restart
  localparam int      LOSES      = ROUNDS / 4;
  localparam realtime REST       = 1us;
  localparam realtime QUIET      = 2us;
  localparam int      LEAST_TAGS = 2;

  `uvm_object_utils(ucie_credit_rescue_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int    rescue_every;
    string rescue_name = "without a rescue";
    if ($value$plusargs("RESCUE_EVERY=%d", rescue_every))
      rescue_name = $sformatf("with a rescue every %0d", rescue_every);
    cfg.fresh_credits = 0;
    few_words         = 8;
    learns            = 1;
    num_words         = 32;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    for (int i = 0; i < ROUNDS; i++) begin
      if (rescue_every > 0 && i > 0 && i % rescue_every == 0)
        start_credits_again();
      if (i == 0) empty_times();
      round_of_traffic(i, rescue_name);
      if (i == 0) for (int die = 0; die < NUM_DIES; die++) check_ways(die);
      if (stands_still()) judge_blocked_traffic();
      if (!links_up() || stands_still()) return;

      // Request that was lost with the link never releases its tag. With too
      // few tags left the traffic would block for this reason and not because
      // of the credits.
      if (opened + LEAST_TAGS > cfg.outstanding) begin
        `uvm_error("credit_case", $sformatf(
          "expected %0d of the %0d tags to be left, %0d requests are lost",
          LEAST_TAGS, cfg.outstanding, opened))
        return;
      end
      try_at(ASKS, i == 0 ? FAR_OFF : NEAR_NS[i % NEAR_NS.size()] * 1ns,
             i == 0);
    end
    if (rescue_every == 0 || lost < LOSES)
      `uvm_error("credit_case", $sformatf(
        "traffic still runs after %0d rounds %s, %0d words lost", ROUNDS, rescue_name,
        lost))
    if (rescue_every > 0) round_of_traffic(ROUNDS, rescue_name);
  endtask

  // One direction can still move slowly while the other one is blocked, and a
  // word in flight isn't lost. If traffic is blocked without a lost word, the
  // credits aren't the reason.
  local task judge_blocked_traffic();
    wait_until_quiet(QUIET);
    if (lost == 0)
      `uvm_error("credit_case",
        "traffic is blocked, but no word with credits was lost before")
  endtask

  local task round_of_traffic(int index, string rescue_name);
    int unsigned earlier [NUM_DIES];
    foreach (earlier[i]) earlier[i] = p_sequencer.m_flow_checker[i].score.moves();
    if (stands_still()) return;
    send_traffic();
    #(REST);
    foreach (earlier[i])
      `uvm_info("credit_rescue", $sformatf(
        "round %0d %s, %0d words lost so far, %0d moves for %s, %0d open",
        index, rescue_name, lost, p_sequencer.m_flow_checker[i].score.moves() - earlier[i],
        ucie_env_cfg::die_name(i),
        p_sequencer.m_flow_checker[i].score.outstanding()), UVM_LOW)
  endtask
endclass
