// Takes the link out of ACTIVE shortly after the word in which the stream
// engine returns credits, once for each of several distances and with either
// die as the requester. PART selects the exit. A retrain stalls FDI first, so
// no word may be lost. The same holds for LinkReset and Disabled, which stall
// as well. LinkError and a reset have no stall, so words may be lost there, but
// only those that were still in flight. The test counts them, since the count
// shows when software has to restart the credits. Software has to be able to
// read that the link went down, and restores the credits with one step.
class ucie_credit_end_vseq extends ucie_link_vseq;
  // Time from the credits to the end of ACTIVE, or to the stall if there is
  // one. The first value is long after both, to measure how long software's
  // request and the traffic take.
  localparam int      DISTANCES_NS [] = '{
    2000, 2, 8, 14, 20, 26, 32, 40, 50, 60, 80, 100};

  // Tolerance around the target, since the clocks have no fixed phase
  localparam realtime NEAR       = 200ns;

  // Request that was lost with the link never releases its tag, and this
  // limit leaves enough tags for the traffic
  localparam int      MOST_OPEN  = 4;

  // Credits are returned within this time after the last answer. Words that
  // wait for credits arrive one by one, each within less than this time.
  localparam realtime QUIET_TIME = 1us;

  // Path of a word, stage by stage, each with its longest time. The stages
  // belong to this controller and this testbench. They are no rule of the spec.
  // In word clocks of the die that sends:
  // - the queue out of the chip clock, one edge to wait for and three stages
  localparam int      TX_QUEUE    = 4;

  // - the edge at which RDI takes the word. Scrambler, frame of Valid and byte
  //   order are in the same clock.
  localparam int      RDI_TAKES   = 1;

  // - with a gated clock, ready comes a word later. A clock parked high has to
  // be low for up to 8 UI ahead of the data, and the die uses this word at
  // either park level.
  localparam int      LOW_FIRST   = 1;

  // - the PHY of this testbench sends up to four words late, less one UI
  localparam int      SENDER      = 4;

  // - the word on the wires
  localparam int      ON_WIRES    = 1;

  // - the word clock of the receiver, which can restart one word after the word
  localparam int      RX_PHASE    = 1;

  // - the edge at which the receiver delivers the word, aligned and descrambled
  localparam int      RX_TAKES    = 1;

  // In chip clocks of the die that receives:
  // - the queue, an edge to wait for and three stages
  localparam int      RX_QUEUE    = 4;

  // - the edge at which the engine takes the word
  localparam int      ENGINE_GETS = 1;

  // Queue may only drop words for LinkError, which then has to follow
  // within this time, or when software resets the die. The spec has no number
  // for this time.
  localparam realtime DROP_LIMIT  = 1us;

  // Rounds of traffic after the restart of the credits
  localparam int      AFTERWARDS = 3;

  // More words would spread the time at which the credits are sent
  protected int few_words = 1;

  // Also corrects the time of the credits after each try, for a test that has
  // to hit them as often as possible
  protected bit learns;

  // Delay from the start of each to its effect
  local realtime request_takes;

  // Time at which software began to reset the controller of a die in this try
  local realtime reset_from [NUM_DIES];
  local realtime credits_take;
  local int      aimed;
  local int      tries;
  protected int  cut;
  protected int  lost;

  // Lost words that were sent while FDI of the first die still showed Active
  protected int lost_in_active;
  protected int opened;

  // Words that had reached FDI and were dropped in the queue behind it
  local int      in_queue;

  // Words after the lost ones that waited and were sent over the next link
  local int      went_on;

  `uvm_object_utils(ucie_credit_end_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    cfg.fresh_credits = 0;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    empty_times();
    send_traffic();
    #(QUIET_TIME);
    for (int i = 0; i < NUM_DIES; i++) check_ways(i);

    // Distances of one die need the times of that die
    for (int asks = 0; asks < NUM_DIES; asks++)
      foreach (DISTANCES_NS[i])
        if (links_up() && !stands_still() && opened < MOST_OPEN)
          try_at(asks, DISTANCES_NS[i] * 1ns, i == 0);
    `uvm_info("credit_end", $sformatf(
      {"%s: %0d tries, %0d near the end of ACTIVE, %0d lost %0d words, %0d ",
       "of them given while FDI showed Active, %0d requests have no answer, ",
       "%0d words after the lost ones were sent on the next link, %0d of the ",
       "lost ones had been at FDI already"},
      cfg.part, tries, aimed, cut, lost, lost_in_active, opened, went_on,
      in_queue),
      UVM_LOW)
    if (opened >= MOST_OPEN)
      `uvm_info("credit_end", $sformatf(
        {"no try after number %0d, as the lost words left %0d requests ",
         "without an answer, the links are %s"}, tries, opened,
        links_up() ? "up" : "down"), UVM_LOW)
    if (2 * aimed < tries)
      `uvm_error("credit_case", $sformatf(
        "expected credits near the end of ACTIVE in half of the tries, actual %0d",
        aimed))
    if (!may_lose()) begin
      if (links_up() && !stands_still()) send_traffic();
      return;
    end
    for (int die = 0; die < NUM_DIES; die++) check_told(die);
    if (!links_up() || stands_still()) return;
    start_credits_again();
    repeat (AFTERWARDS) if (!stands_still()) send_traffic();
  endtask

  // Returns whether words may be lost. The spec allows this for a link that
  // ends without a stall
  local function bit may_lose();
    return cfg.part inside {"error", "one_die", "both_dies"};
  endfunction

  protected function void empty_times();
    foreach (p_sequencer.m_word_agent[i]) begin
      p_sequencer.m_word_agent[i].word_vif.restart_times();
    end
  endfunction

  // Returns the longest time of a word from one engine to FDI of the other die,
  // for the rate, the width, the clock mode and the chip clock of this run and
  // the stages above. Each word ahead of it adds its own time on the wires.
  //
  // Sum assumes the worst phases of all clocks, so it can have room for one
  // more stage of the mainband. `word_stage_checker` counts those stages one by
  // one. The sum can't hide a lost word. Each word of the first round is
  // compared with the sum. The check fails if one took longer, and reports the
  // margin otherwise. A word that is lost with less time than that is counted
  // and printed with its times, so a larger loss is also reported.
  local function realtime time_to_fdi(int die, int ahead);
    int      lanes = $countones(cfg.log[die].tx_lanes());
    realtime word  = UI_PER_WORD * 1000.0 / rate_gts(cfg.rate) * 1ps *
                     UCIE_LANES / lanes;
    int      words = TX_QUEUE + RDI_TAKES + SENDER + ON_WIRES + RX_PHASE +
                     RX_TAKES + ahead;
    realtime gives = 2 * cfg.clock_vif[die].chip_half_ps * 1ps;
    if (cfg.clock_of(die) == ClkModeGated) words += LOW_FIRST;
    return gives + words * word;
  endfunction

  // Adds the time to the engine
  local function realtime time_needed(int die, int ahead);
    return time_to_fdi(die, ahead) + (RX_QUEUE + ENGINE_GETS) * 2 *
           cfg.clock_vif[NUM_DIES - 1 - die].chip_half_ps * 1ps;
  endfunction

  // Checks that all words before the first try have arrived, so that none is in
  // flight when the counts are compared, and that none took longer than
  // time_needed(). Otherwise that time would also be wrong for the lost words.
  protected function void check_ways(int die);
    virtual word_if source_word_vif = p_sequencer.m_word_agent[die].word_vif;
    virtual word_if sink_word_vif   = p_sequencer.m_word_agent[NUM_DIES - 1 - die].word_vif;
    realtime        most, needed, tightest = 1s;
    if (source_word_vif.given_at.size() == 0 || source_word_vif.given_at.size()
        != sink_word_vif.got_at.size())
      `uvm_error("credit_case", $sformatf(
        "expected all %0d words of %s to arrive before the first try, actual %0d",
        source_word_vif.given_at.size(), ucie_env_cfg::die_name(die), sink_word_vif.got_at.size()))
    if (source_word_vif.given_at.size() != sink_word_vif.fdi_at.size())
      `uvm_error("credit_case", $sformatf(
        "expected all %0d words of %s at FDI before the first try, actual %0d",
        source_word_vif.given_at.size(), ucie_env_cfg::die_name(die), sink_word_vif.fdi_at.size()))
    foreach (source_word_vif.given_at[i]) begin
      realtime elapsed;
      if (i >= sink_word_vif.got_at.size() || i >= sink_word_vif.fdi_at.size()) break;
      if (sink_word_vif.fdi_at[i] - source_word_vif.given_at[i] > time_to_fdi(die,
          source_word_vif.ahead[i]))
        `uvm_error("credit_case", $sformatf(
          "expected a word of %s at FDI within %0.1f ns, actual %0.1f",
          ucie_env_cfg::die_name(die), time_to_fdi(die, source_word_vif.ahead[i]) / 1ns,
          (sink_word_vif.fdi_at[i] - source_word_vif.given_at[i]) / 1ns))
      elapsed = sink_word_vif.got_at[i] - source_word_vif.given_at[i];
      needed  = time_needed(die, source_word_vif.ahead[i]);
      if (elapsed > most) most = elapsed;
      if (needed - elapsed < tightest) tightest = needed - elapsed;
      if (elapsed > needed)
        `uvm_error("credit_case", $sformatf(
          "expected a word of %s after %0d others within %0.1f ns, actual %0.1f",
          ucie_env_cfg::die_name(die), source_word_vif.ahead[i], needed / 1ns, elapsed / 1ns))
    end
    `uvm_info("credit_end", $sformatf(
      {"%0d words of %s, the longest took %0.1f ns, and each had at least ",
       "%0.1f ns to spare"}, source_word_vif.given_at.size(), ucie_env_cfg::die_name(die),
      most / 1ns, tightest / 1ns), UVM_LOW)
  endfunction

  // Word that had its full travel time before the link itself ended has to
  // arrive. The link ends when RDI of the first die leaves Active, as the PHY
  // delivers no word after that. FDI shows it later, so words sent in between
  // can be lost with the link, and are counted.
  //
  // Engine of the other die shows which words arrived. A die that software
  // resets clears its own queue behind FDI, and LinkError makes the queue drop
  // its remaining words. Neither is caused by the controller, so in these cases
  // a word has arrived once it was at FDI. LinkError may only drop words that
  // the queue had no time to deliver.
  local function void check_lost(int die, int gone, realtime ended,
                                 realtime fdi_ended, bit is_reset);
    virtual word_if word_vif = p_sequencer.m_word_agent[die].word_vif;
    realtime        dropped  = p_sequencer.m_word_agent[NUM_DIES - 1 - die].word_vif.dropped_at;
    int             first, last_count, arrived;

    // Queue stops a few clocks before the state changes on RDI
    if (!is_reset) begin
      check_drop(NUM_DIES - 1 - die, dropped);
      if (dropped > 0 && dropped < ended) ended = dropped;
    end
    if (gone > word_vif.given_at.size()) begin
      `uvm_error("credit_case", $sformatf(
        "expected at most the %0d words of %s in this try to be lost, actual %0d",
        word_vif.given_at.size(), ucie_env_cfg::die_name(die), gone))
      return;
    end
    if (gone > 0) first = find_gap(die, gone);
    else first = word_vif.given_at.size();
    last_count = first + (gone > 0 ? gone : 0);
    arrived    = words_at_fdi(die, is_reset);
    if (arrived < first) arrived = first;
    check_taken(die, arrived);
    if (arrived > first) begin
      in_queue += arrived - first;
      if (is_reset) first = arrived;
      else check_queue(die, first, arrived < last_count ? arrived : last_count,
                              ended);
    end
    for (int i = first; i < last_count; i++) begin
      realtime needed = is_reset ? time_to_fdi(die, word_vif.ahead[i]) :
                                   time_needed(die, word_vif.ahead[i]);
      if (word_vif.given_at[i] < fdi_ended) begin
        lost_in_active++;
        `uvm_info("lost_word", $sformatf(
          {"a lost word of %s was given %0.1f ns before the end and %0.1f ",
           "ns before FDI left Active, and it needs up to %0.1f ns"},
          ucie_env_cfg::die_name(die), (ended - word_vif.given_at[i]) / 1ns,
          (fdi_ended - word_vif.given_at[i]) / 1ns, needed / 1ns), UVM_LOW)
      end
      if (word_vif.given_at[i] + needed < ended)
        `uvm_error("word_with_enough_time_arrives", $sformatf(
          {"expected a word of %s to arrive that needs %0.1f ns and was given ",
           "%0.1f ns before the link ended, it is lost"},
          ucie_env_cfg::die_name(die), needed / 1ns,
          (ended - word_vif.given_at[i]) / 1ns))
    end
  endfunction

  local function void check_drop(int die, realtime dropped);
    realtime failed = cfg.phy_log_vif[die].rdi_went_to[FdiStateLinkError];
    if (dropped > 0 && !(failed >= dropped && failed <= dropped + DROP_LIMIT) &&
        !(reset_from[die] > 0 && dropped >= reset_from[die]))
      `uvm_error("drop_without_error", $sformatf(
        "expected RDI of %s in LinkError within %0.1f ns of the drop at %0.1f ns",
        ucie_env_cfg::die_name(die), DROP_LIMIT / 1ns, dropped / 1ns))
  endfunction

  // Word that waited at FDI for longer than the delay of the queue has to be
  // at the engine before LinkError clears the queue
  local function void check_queue(int die, int first, int behind,
                                  realtime ended);
    int             remote_die    = NUM_DIES - 1 - die;
    virtual word_if sink_word_vif = p_sequencer.m_word_agent[remote_die].word_vif;
    realtime        needed = (RX_QUEUE + ENGINE_GETS) * 2 *
                             cfg.clock_vif[remote_die].chip_half_ps * 1ps;
    for (int i = first; i < behind; i++)
      if (sink_word_vif.fdi_at[i] + needed < ended)
        `uvm_error("lost_in_queue", $sformatf(
          {"expected word %0d of %s to leave the queue within %0.1f ns, it was ",
           "at FDI %0.1f ns before the queue stopped and is lost"}, i,
          ucie_env_cfg::die_name(die), needed / 1ns,
          (ended - sink_word_vif.fdi_at[i]) / 1ns))
  endfunction

  // Returns the number of words that the controller of the other die had
  // delivered at FDI when its reset began, or otherwise when its link went
  // down. They have to be the first ones sent, unchanged.
  local function int words_at_fdi(int die, bit is_reset);
    int             remote_die      = NUM_DIES - 1 - die;
    virtual word_if source_word_vif = p_sequencer.m_word_agent[die].word_vif;
    virtual word_if sink_word_vif   = p_sequencer.m_word_agent[remote_die].word_vif;
    realtime        ended;
    ended = is_reset ?
        sink_word_vif.reset_at : p_sequencer.m_fdi_monitor[remote_die].fdi_vif.left_active;
    if (is_reset && sink_word_vif.reset_at == 0)
      `uvm_error("credit_case", $sformatf(
        "expected a reset of %s in this try, there was none",
        ucie_env_cfg::die_name(remote_die)))
    foreach (sink_word_vif.fdi_at[i]) begin
      if (sink_word_vif.fdi_at[i] >= ended) break;

      // Engine's words are narrower than FDI, so the remaining bits are
      // undriven
      if (i >= source_word_vif.given_data.size() ||
          (sink_word_vif.fdi_data[i] ==? source_word_vif.given_data[i]) !== 1'b1) begin
        // Without a reset find_gap() compares the engine's words
        if (!is_reset) break;
        `uvm_error("words_before_reset_arrive", $sformatf(
          "expected word %0d of %s at FDI before the end as it was given", i,
          ucie_env_cfg::die_name(die)))
      end
      words_at_fdi++;
    end
  endfunction

  // Words that the PHY of the other die delivered while that die's FDI was
  // still in Active have arrived, and no end of the link may drop them. This
  // Adapter forwards a word in the clock in which it receives it, so the last
  // clock before a reset is no exception.
  local function void check_taken(int die, int arrived);
    int             remote_die    = NUM_DIES - 1 - die;
    virtual word_if sink_word_vif = p_sequencer.m_word_agent[remote_die].word_vif;
    realtime        ended         = p_sequencer.m_fdi_monitor[remote_die].fdi_vif.left_active;
    int             taken;
    foreach (sink_word_vif.rdi_at[i])
      if (sink_word_vif.rdi_at[i] < ended && (sink_word_vif.reset_at == 0 ||
                                   sink_word_vif.rdi_at[i] < sink_word_vif.reset_at)) taken++;
    if (arrived < taken)
      `uvm_error("lost_when_taken", $sformatf(
        {"expected the first %0d words of %s to arrive, as %s took them ",
         "before its link went down, but only %0d did"}, taken,
        ucie_env_cfg::die_name(die), ucie_env_cfg::die_name(remote_die), arrived))
    `uvm_info("loss_bound", $sformatf(
      "%0d words of %s taken before the end, %0d arrived ahead of the loss",
      taken, ucie_env_cfg::die_name(die), arrived), UVM_LOW)
  endfunction

  // Link ends once per try, so the lost words are consecutive. The words that
  // wait after them for the new link still have to arrive, unchanged and in
  // order. Returns the first lost word. If the same word was sent several
  // times, this is the last one that matches, which makes no difference to the
  // check.
  local function int find_gap(int die, int gone);
    virtual word_if source_word_vif = p_sequencer.m_word_agent[die].word_vif;
    virtual word_if sink_word_vif   = p_sequencer.m_word_agent[NUM_DIES - 1 - die].word_vif;
    int             first;
    while (first < sink_word_vif.got_data.size() &&
           sink_word_vif.got_data[first] === source_word_vif.given_data[first]) first++;
    for (int i = first; i < sink_word_vif.got_data.size(); i++)
      if (sink_word_vif.got_data[i] !== source_word_vif.given_data[i + gone]) begin
        `uvm_error("words_before_reset_arrive", $sformatf(
          {"expected the %0d words of %s that are lost to follow each other ",
           "after number %0d, but number %0d that arrived is not number %0d ",
           "that was given"}, gone, ucie_env_cfg::die_name(die), first, i,
          i + gone))
        break;
      end
    if (first < sink_word_vif.got_data.size()) went_on += sink_word_vif.got_data.size() - first;
    return first;
  endfunction

  // Each try took the link down, and software hasn't cleared the status since
  local task check_told(int die);
    ucie_link_event_seq   link   = ucie_link_event_seq::type_id::create("link");
    ucie_error_status_seq errors =
      ucie_error_status_seq::type_id::create("errors");
    start_on(die, link);
    start_on(die, errors);
    `uvm_info("credit_end", $sformatf(
      {"%s after %0d lost words and %0d requests without an answer: Link ",
       "Status %b, changed %b, uncorrectable 0x%0h, correctable 0x%0h"},
      ucie_env_cfg::die_name(die), lost, opened, link.link_status, link.changed,
      errors.uncorrectable, errors.correctable), UVM_LOW)
    if (!link.changed)
      `uvm_error("link_status_changed_after_loss", $sformatf(
        "expected Link Status changed 1 on %s, its link went down %0d times",
        ucie_env_cfg::die_name(die), tries))
  endtask

  // Die A sends all the requests, so the last word of all contains its credits
  protected task try_at(int asks, realtime distance, bit measures);
    virtual fdi_if  fdi_vif        = p_sequencer.m_fdi_monitor[asks].fdi_vif;
    virtual fdi_if  remote_fdi_vif = p_sequencer.m_fdi_monitor[NUM_DIES - 1 - asks].fdi_vif;
    virtual word_if word_vif       = p_sequencer.m_word_agent[0].word_vif;
    realtime        wait_for       = credits_take + distance - request_takes;
    realtime        sent_at, asked_at, credits_at, ended, fdi_ended;
    int unsigned    gap [NUM_DIES];
    int             gone, open;
    if (may_lose())
      foreach (p_sequencer.m_flow_checker[i])
        p_sequencer.m_flow_checker[i].score.allow_loss();
    foreach (gap[i]) gap[i] = on_the_way(i);
    empty_times();
    if (measures) wait_for = distance;
    fork
      begin
        if (wait_for < 0) #(-wait_for);
        sent_at = $realtime;
        send_few(credits_at, word_vif);
      end
      begin
        if (wait_for > 0) #(wait_for);
        asked_at = $realtime;
        end_link(asks);
      end
    join
    void'(check_link_up({"after ", cfg.part}));
    wait_until_quiet();
    ended = first_end(asked_at, cfg.phy_log_vif[asks].left_active,
                          cfg.phy_log_vif[NUM_DIES - 1 - asks].left_active);
    fdi_ended = first_end(asked_at, fdi_vif.left_active, remote_fdi_vif.left_active);
    foreach (gap[i]) begin
      int its_own = int'(on_the_way(i)) - int'(gap[i]);
      if (may_lose()) check_lost(i, its_own, ended, fdi_ended,
                                 cfg.part == "both_dies" ||
                                 cfg.part == "one_die" && i != asks);
      gone += its_own;
    end
    if (may_lose()) begin
      foreach (p_sequencer.m_flow_checker[i])
        open += p_sequencer.m_flow_checker[i].score.end_loss(gone > 0);
    end else begin
      open = p_sequencer.m_flow_checker[0].score.outstanding();
    end
    opened += open;
    tries++;

    // Traffic in flight can delay the request, so each try corrects the next
    // one
    request_takes = fdi_vif.last_words - asked_at;
    if (measures || learns) credits_take = credits_at - sent_at;
    if (!measures) aimed += word_near(fdi_vif.last_words);
    `uvm_info("credit_end", $sformatf(
      {"%s by %s, %0.1f ns wanted, the last word %0.1f ns before the end, ",
       "with %0.1f ns of stall, %0d words lost, %0d requests have no answer"},
      cfg.part, ucie_env_cfg::die_name(asks), distance / 1ns,
      (fdi_vif.last_words - credits_at) / 1ns,
      (fdi_vif.left_active - fdi_vif.last_words) / 1ns, gone, open), UVM_LOW)
    if (gone < 0)
      `uvm_error("word_twice", $sformatf(
        "expected only words that the other die gave, actual %0d more", -gone))
    if (cfg.part == "retrain" && gone > 0)
      `uvm_error("retrain_lost", $sformatf(
        "expected every word to get through a retrain, %0d did not", gone))
    if (gone <= 0) return;
    cut++;
    lost += gone;
  endtask

  // Returns the earlier of two times, unless the second is from before this try
  local static function realtime first_end(realtime from, realtime first_time,
                                           realtime second_time);
    return second_time > from && second_time < first_time ? second_time : first_time;
  endfunction

  // Returns whether either die sent a word around the end of ACTIVE. A die that
  // hasn't received the notification can send one shortly after it.
  local function bit word_near(realtime ended);
    foreach (p_sequencer.m_word_agent[i]) begin
      virtual word_if word_vif = p_sequencer.m_word_agent[i].word_vif;
      foreach (word_vif.given_at[w])
        if (word_vif.given_at[w] > ended - NEAR &&
            word_vif.given_at[w] < ended + NEAR) return 1;
    end
    return 0;
  endfunction

  // Engine with a single credit left sends one word for each returned
  // credit, so late words aren't lost while traffic still moves
  protected task wait_until_quiet(realtime quiet_time = QUIET_TIME);
    int unsigned last_count, now;
    realtime     start = $realtime;
    do begin
      if ($realtime - start > cfg.traffic_limit) begin
        `uvm_error("traffic_time_limit", "words are still transferred at the time limit")
        return;
      end
      last_count = now;
      #(quiet_time);
      now = 0;
      foreach (p_sequencer.m_flow_checker[i])
        now += p_sequencer.m_flow_checker[i].score.moves() +
               p_sequencer.m_word_agent[i].word_vif.given +
                   p_sequencer.m_word_agent[i].word_vif.got;
    end while (now != last_count);
  endtask

  // Returns the number of words sent by one die's engine and never received by
  // the other
  local function int unsigned on_the_way(int die);
    return p_sequencer.m_word_agent[die].word_vif.given -
           p_sequencer.m_word_agent[NUM_DIES - 1 - die].word_vif.got;
  endfunction

  // Stops waiting for answers that were lost with the link, which the flow
  // checker has counted
  local task send_few(output realtime credits_at, input virtual word_if word_vif);
    fork
      begin
        tl_traffic_seq seq = tl_traffic_seq::type_id::create("seq");
        seq.num_words = few_words;
        seq.start(p_sequencer.request_sequencer[0]);
        #(NEAR);
      end
      #(QUIET_TIME * 2);
    join_any
    credits_at = word_vif.last_given;
  endtask

  local task end_link(int die);
    int other = NUM_DIES - 1 - die;
    reset_from = '{default: 0};
    if (cfg.wants_only("retrain")) begin
      fork
        serve_retrain(die, ucie_retrain_seq::type_id::create("redo"), 1);
        serve_retrain(other, ucie_retrain_seq::type_id::create("redo"), 0);
      join
      return;
    end
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    case (1)
      cfg.wants_only("error"): begin
        ucie_protocol_seq protocol =
          ucie_protocol_seq::type_id::create("protocol");
        protocol.error = 1;
        start_on(die, protocol);
        #(DOWN_REST);
        request(die, LinkDownStays);
        serve_training('{default: 1'b1});
      end
      cfg.wants_only("link_reset"): begin
        reset_link(die, LinkDownReset);
        restart_link(die);
      end
      cfg.wants_only("disabled"): begin
        reset_link(die, LinkDownDisabled);
        restart_link(die);
      end
      cfg.wants_only("one_die"): begin
        reset_from[die] = $realtime;
        start_on(die, ucie_hold_reset_seq::type_id::create("hold"));
        #(DOWN_REST);
        reset_from[other] = $realtime;
        start_on(other, ucie_hold_reset_seq::type_id::create("hold"));
        train_links(1);
      end
      cfg.wants_only("both_dies"): begin
        hold_in_reset();
        train_links(1);
      end
      default: `uvm_fatal("broken_case", {"no way out named ", cfg.part})
    endcase
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask
endclass
