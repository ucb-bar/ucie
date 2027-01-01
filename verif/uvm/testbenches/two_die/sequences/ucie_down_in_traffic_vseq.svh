// One die requests LinkReset or Disabled while words are sent in both
// directions, and a retrain of either die starts around its remote's answer.
// The requesting die sends until the answer, as the spec allows, so its last
// words are still in flight when the remote has answered and stalls its RDI.
// Both the retrain and the link down stop the data with a stall first, so none
// of these words may be lost.
class ucie_down_in_traffic_vseq extends ucie_retrain_race_vseq;
  // Time from the first bit of the answer to the stall that the retrain causes.
  // A die that has answered starts no retrain itself, so its stalls begin well
  // before the answer and last beyond it.
  localparam int      TARGETS_NS [] = '{
    -140, -160, 0, -180, -150, 60, -200, -170, 120, -220, -160, 180};
  localparam int      SPREAD_PS    = 10000;

  // Words of one try take longer than the link needs to go down
  localparam int TRY_WORDS = 192;
  localparam int BEFORE_NS = 300;

  // Next retrain starts earlier by this much after one that was too late
  localparam realtime TOO_LATE     = 60ns;

  // Minimum number of tries of each kind in a run. A retrain of the die that
  // answered is rarely in time.
  localparam int LEAST_STALLED = 2;
  localparam int LEAST_BEHIND  = 1;
  localparam int MOST_MORE     = 8;

  local realtime     answer_takes [NUM_DIES];

  // Initial estimate of the time from a retrain request to its stall, for the
  // die that answered and for the one that requested. The tries correct it
  local realtime stall_takes [NUM_DIES] = '{20ns, 180ns};
  local bit      traffic_done;

  // Number of tries in which a retrain stalled RDI after the answer, and of
  // those in which a word arrived after both the answer and the stall
  local int unsigned stalled;
  local int unsigned words_behind;
  local int unsigned tries;

  `uvm_object_utils(ucie_down_in_traffic_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int first = $urandom_range(NUM_DIES - 1);
    fork
      start_memories();
    join_none
    bring_up_and_check();

    // Runs without a retrain first, to measure the time of the answer
    for (int die = 0; die < NUM_DIES; die++)
      if (links_up()) go_down_once(die, LinkDownReset, 1, 0, 0, 0);
    foreach (TARGETS_NS[i])
      if (links_up())
        go_down_once((first + i) % NUM_DIES,
                     i / NUM_DIES % 2 ? LinkDownDisabled : LinkDownReset,
                     TARGETS_NS[i] < 0 || $urandom_range(1) > 0, 1,
                     TARGETS_NS[i] >= 0, TARGETS_NS[i] * 1ns +
                     $urandom_range(SPREAD_PS) * 1ps);

    // It is random whether that retrain is in time and a word is still in
    // flight
    for (int more = 0;
         more < MOST_MORE && words_behind < LEAST_BEHIND && links_up(); more++)
      go_down_once((first + more) % NUM_DIES,
                   more / NUM_DIES % 2 ? LinkDownDisabled : LinkDownReset, 1, 1,
                   0, TARGETS_NS[0] * 1ns + $urandom_range(SPREAD_PS) * 1ps);
    `uvm_info("down_traffic", $sformatf(
      {"%0d links ended in traffic, %0d with a retrain after the answer, words ",
       "arrived after both the answer and the stall in %0d"}, tries, stalled,
      words_behind), UVM_LOW)
    if (words_behind < LEAST_BEHIND || stalled < LEAST_STALLED)
      `uvm_error("down_traffic_case", $sformatf(
        {"expected %0d tries with words after both the answer and the stall, ",
         "and %0d with a stall after the answer, actual %0d and %0d"},
        LEAST_BEHIND, LEAST_STALLED, words_behind, stalled))
    if (links_up()) send_traffic();
  endtask

  local task go_down_once(int asks, link_down_e down, bit whole_words,
                          bit retrains, bit asker_retrains, realtime target);
    int          answers = NUM_DIES - 1 - asks;
    int          starts  = asker_retrains ? asks : answers;
    int unsigned earlier [NUM_DIES];
    int unsigned gap     [NUM_DIES];
    realtime     asked, wrote, answered;
    string       what;
    foreach (earlier[i]) earlier[i] = p_sequencer.m_down_checker[i].count(down);
    #(WORDS_REST);
    foreach (gap[i]) begin
      gap[i] = missing(i);
      p_sequencer.m_word_agent[i].take_over(whole_words);
      p_sequencer.m_word_agent[i].word_vif.sends_on = whole_words && i == asks;
      if (whole_words) p_sequencer.m_word_scoreboard[i].allow_loss(1);
      p_sequencer.m_word_agent[i].word_vif.restart_times();
    end
    over         = 0;
    traffic_done = 0;
    fork
      begin
        if (whole_words) send_both_ways();
        else traffic_both_ways();
        traffic_done = 1;
      end
    join_none
    #($urandom_range(BEFORE_NS, BEFORE_NS / 2) * 1ns);
    fork
      serve_when_asked(0);
      serve_when_asked(1);
      begin
        fork
          begin
            asked = $realtime;
            request(asks, down);
          end
          if (retrains) begin
            realtime wait_for = answer_takes[asks] + target -
                                stall_takes[asker_retrains];
            if (wait_for > 0) #(wait_for);
            wrote = $realtime;
            start_on(starts, ucie_second_retrain_seq::type_id::create("redo"));
          end
        join
        wait_down(down, earlier);
        end_serving();
      end
    join
    p_sequencer.m_word_agent[asks].word_vif.sends_on = 0;
    answered = cfg.log[answers].sent_at[answer_to(down)];
    if (answered > asked) answer_takes[asks] = answered - asked;
    tries++;
    what = $sformatf("%s requested by %s", rest_state(down).name(),
                     ucie_env_cfg::die_name(asks));
    if (retrains)
      look_at_stall(answers, asker_retrains, wrote, answered, what);
    foreach (earlier[i]) check_states(i, rest_state(down));
    restart_link(asks);
    wait_for_traffic(what);
    foreach (gap[i]) begin
      check_all_there(i, whole_words, gap[i], what);
      p_sequencer.m_word_agent[i].take_over(0);
    end
  endtask

  // Retrain that is too late finds the link already down, and the die then
  // has none to serve
  local task serve_when_asked(int die);
    serving++;
    while (!over) begin
      #(LOOK_TIME);
      if (cfg.log[die].state() == LtsmStatePhyRetrain) begin
        ucie_retrain_seq redo = ucie_retrain_seq::type_id::create("redo");
        redo.starts = 0;
        serve_retrain(die, redo, 0);
      end
    end
    serving--;
  endtask

  local task send_both_ways();
    fork begin
      foreach (p_sequencer.m_word_agent[i]) begin
        automatic int die = i;
        fork
          begin
            word_traffic_seq seq = word_traffic_seq::type_id::create("seq");
            seq.bits_alone   = 0;
            seq.random_words = TRY_WORDS;
            seq.start(p_sequencer.m_word_agent[die].sequencer);
          end
        join_none
      end
      wait fork;
    end join
  endtask

  // Stall ends with Active, so all words that arrive before this time
  // arrive with RDI stalled
  local function void look_at_stall(int die, bit asker_retrains, realtime wrote,
                                    realtime answered, string what);
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    virtual word_if    word_vif    = p_sequencer.m_word_agent[die].word_vif;
    realtime           stall       = phy_log_vif.stall_for_retrain;
    int                behind;
    if (stall < wrote) begin
      `uvm_info("down_traffic", {"no retrain with ", what}, UVM_LOW)
      stall_takes[asker_retrains] += TOO_LATE;
      return;
    end

    // The other die's stall occurs at the same time however early its retrain
    // starts, so its start time is kept once it was in time
    if (asker_retrains) stall_takes[1] = stall - wrote;
    foreach (word_vif.rdi_at[i])
      if (word_vif.rdi_at[i] > stall && word_vif.rdi_at[i] > answered &&
          word_vif.rdi_at[i] <= phy_log_vif.left_active) behind++;
    `uvm_info("down_traffic", $sformatf(
      {"%s, a retrain of the die that %s stalls RDI %0.1f ns after the ",
       "answer, %0.1f ns ahead of the end of Active, %0d words arrived after both"},
      what, asker_retrains ? "asked" : "answered", (stall - answered) / 1ns,
      (phy_log_vif.left_active - stall) / 1ns, behind), UVM_LOW)
    stalled      += stall > answered;
    words_behind += behind > 0;
  endfunction

  local task wait_for_traffic(string what);
    realtime start = $realtime;
    while (!traffic_done && $realtime - start < cfg.traffic_limit)
      #(LOOK_TIME);
    if (!traffic_done)
      `uvm_error("down_traffic_held", $sformatf(
        "expected the traffic to continue after %s, it stopped", what))
    #(WORDS_LIMIT);
  endtask

  local function void check_all_there(int die, bit whole_words,
                                      int unsigned gap, string what);
    int unsigned lost, places;
    if (whole_words) p_sequencer.m_word_scoreboard[die].end_loss(lost, places);
    else lost = missing(die) - gap;
    if (lost > 0)
      `uvm_error("down_traffic_lost", $sformatf(
        "expected every word of %s to arrive with %s, %0d did not",
        ucie_env_cfg::die_name(die), what, lost))
  endfunction

  // Returns the number of words sent by one die's engine and not received by
  // the other
  local function int unsigned missing(int die);
    return p_sequencer.m_word_agent[die].word_vif.given -
           p_sequencer.m_word_agent[NUM_DIES - 1 - die].word_vif.got;
  endfunction

  // Conditional expression with two strings of different length would pad the
  // shorter one
  local static function string answer_to(link_down_e down);
    if (down == LinkDownReset) return "LinkMgmt.Adapter0.Rsp.LinkReset";
    return "LinkMgmt.Adapter0.Rsp.Disable";
  endfunction
endclass
