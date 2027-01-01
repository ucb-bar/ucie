typedef enum int {
  AdapterDataWordDownCorrect,
  AdapterDataWordUpCorrect,
  AdapterDataWordUpMarkedBad,
  AdapterDataErrorUpForwarded,
  AdapterDataWordDownAtOnce,
  AdapterDataWordUpAtOnce,
  AdapterDataWordsUpBeforeExit,
  AdapterDataWordsDownBeforeExit,
  AdapterDataWordsDownBeforeRetrain,
  AdapterDataWordsDownAllSent,
  AdapterDataWordsUpAllSent
} adapter_data_rule_e;

// Raw Format passes every word on unchanged and in order. Words are only lost
// when the link goes down, and upward also while the receiver is closed. An
// error of the PHY keeps its position among the words, with a word or alone
class adapter_data_scoreboard extends adapter_checker #(adapter_data_rule_e);
  `uvm_component_utils(adapter_data_scoreboard)

  typedef struct {
    layer_flit word;
    realtime   arrival;
    bit        may_be_lost;
    bit        is_excused;
  } waiting_word_s;

  // FDI's pl_error "can occur only when FDI receiver is Active". The spec has
  // no time for the opening. As a limit of the testbench, an error may be lost
  // until the Adapter has sampled the pins at its next control clock. A PHY may
  // keep pl_valid high with it, and that Flit is discarded anyway. No valid
  // word can arrive that early, as the remote waits for {Rsp.Active}, so a lost
  // word is always reported. With one clock for all interfaces no loss is
  // allowed
  local receiver_opening opening;
  local int unsigned errors_excused;

  // Words in flight through the Adapter
  local waiting_word_s downward[$];
  protected waiting_word_s upward[$];

  local bit receiver_is_shut;

  // FDI reports an error only to an open receiver, and the receiver is still
  // closed at the start of a new link
  local bit receiver_is_open;

  // After our answer to an exit request of the remote, words may still be in
  // flight. They must be delivered until RDI leaves Active or the timeout ends.
  // "The initiating Adapter transitions ... upon receiving the sideband message
  // response", so the remote may send until it has received our answer. A stall
  // of RDI doesn't end this, as it may belong to a Retrain that is unrelated to
  // the exit. If the remote has answered a request of ours, this Adapter is the
  // initiating one
  local realtime answered_at = adapter_env_config::NEVER;
  local bit path_may_shut;

  // FDI went down before any of these events, so words that arrive on RDI after
  // that are lost
  local bit has_left_early;

  // Stall request of the PHY, to detect words that arrive during a stall
  local virtual rdi_if rdi_vif;
  protected bit rdi_is_stalled;
  protected realtime rdi_stall_began = -1s;

  // Words passed up to FDI while the path had to stay open for them
  local int unsigned words_after_answer;

  // Part of them that arrived while the PHY stalled RDI
  int unsigned words_in_stall;
  local int unsigned words_down;
  local int unsigned words_up;

  // Words accepted since FDI entered its state and lost with the link
  local int unsigned lost_in_state;

  // Losses that the spec allows. The report shows them, so that a run that
  // loses every word is noticed
  local int unsigned lost_down;
  local int unsigned lost_up;

  covergroup opening_errors with function sample(int unsigned edges);
    option.per_instance = 1;
    option.comment = "receive clocks since a lone error has to show on FDI";
    clocks: coverpoint edges {
      bins while_opening = {0};
      bins first_owed = {1};
      bins later = {[2:$]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    opening = receiver_opening::type_id::create("opening");
    opening_errors = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", opening.fdi_vif))
      `uvm_fatal("no_interface", "no fdi_if named vif")
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no rdi_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      opening.run();
      watch_stall();
    join
  endtask

  local task watch_stall();
    forever begin
      bit was_stalled = rdi_is_stalled;
      rdi_is_stalled = rdi_vif.pl_stallreq === 1;
      if (!was_stalled && rdi_is_stalled) rdi_stall_began = $realtime;
      @(rdi_vif.pl_stallreq);
    end
  endtask

  virtual function string rule_name(adapter_data_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    lost_down += downward.size();
    downward.delete();
    lost_in_state = 0;
    forget_upward();
    receiver_is_shut = 0;
    receiver_is_open = 0;
    forget_exit();
  endfunction

  local function void forget_exit();
    answered_at = adapter_env_config::NEVER;
    path_may_shut = 0;
    has_left_early = 0;
  endfunction

  protected function bit has_answered();
    return answered_at != adapter_env_config::NEVER;
  endfunction

  protected function bit is_held_open();
    return has_answered() && !may_be_shut();
  endfunction

  local function bit may_be_shut();
    return path_may_shut ||
           has_answered() && cfg.handshake_timeout != 0 &&
           $realtime - answered_at + cfg.crossing_time() >=
           cfg.earliest(cfg.handshake_timeout);
  endfunction

  virtual function void note_fdi_word(layer_flit word);
    `uvm_info("fdi", word.convert2string(), UVM_HIGH)
    if (word.is_error_alone) check_lone_error(word);
    else if (word.direction == LayerDirectionUpward) check_up(word);

    // Until FDI has followed RDI down, its Active belongs to the old link. The
    // next link may already be in Active, but the remote can't accept a word
    // yet
    else if (is_link_down(link.rdi) || link.is_fdi_behind()) begin
      lost_down++;
      lost_in_state++;
    end else downward.push_back('{word, note_arrival(word), 0, 0});
  endfunction

  virtual function void note_rdi_word(layer_flit word);
    `uvm_info("rdi", word.convert2string(), UVM_HIGH)
    if (word.direction == LayerDirectionDownward) check_down(word);

    // Framing error arrives before the remote may send, with or without
    // pl_valid
    else if (has_left_early && !word.has_error && !may_be_shut()) begin
      lost_up++;
      `AGENT_CHECK_RULE(AdapterDataWordsUpBeforeExit, 0,
                  ("expected FDI up as long as RDI hands over words, %s",
                   {"actual ", status_name(link.fdi)}))
    end else if (receiver_is_shut && opening.edges_open() == 0 &&
             (word.has_error || !has_to_stay_open()) ||
             word.has_error && !is_open_for_errors())
      lost_up++;
    else begin
      if (rdi_is_stalled && is_held_open() && !word.has_error)
        words_in_stall++;
      expect_up(word);
    end
  endfunction

  // Receiver that closes without an exit is no reason to lose a word. In
  // Active it only closes for an exit that both dies know of or for LinkError
  local function bit has_to_stay_open();
    return is_active(link.rdi) && is_active(link.fdi) && !may_be_shut() &&
           rdi_vif.lp_linkerror === 0;
  endfunction

  // Data clock may sample the pins before the monitor reports their event
  local function bit is_open_for_errors();
    return receiver_is_open || opening.edges_open() != 0;
  endfunction

  local function void expect_up(layer_flit word);
    int unsigned edges = opening.edges_open();
    bit is_excused = cfg.m_fdi_agent_cfg.has_separate_clocks && word.has_error &&
                     opening.is_settling();
    if (word.is_error_alone && edges != 0) begin
      `uvm_info("lone_error", $sformatf(
          "%0d receive clocks after FDI's receiver opened", edges), UVM_MEDIUM)
      note_opening_error();
    end
    upward.push_back('{word, note_arrival(word),
                       is_excused || may_be_shut() ||
                       word.status == StatusLinkError, is_excused});
  endfunction

  local function void note_opening_error();

    // With one clock for all interfaces the first edge already counts
    int unsigned edges = cfg.m_fdi_agent_cfg.has_separate_clocks ? opening.edges_settled()
                                                     : opening.edges_open();
    opening_errors.sample(edges);
    if (edges == 0) situation_log::note("error_while_opening");
    if (edges == 1) situation_log::note("error_at_first_pending_edge");
  endfunction

  local function void forget_upward();
    while (upward.size() != 0) lose_first();
  endfunction

  local function void lose_first();
    errors_excused += upward[0].is_excused;
    void'(upward.pop_front());
    lost_up++;
  endfunction

  protected virtual function realtime note_arrival(layer_flit word);
    return $realtime;
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (packet.is_stall() || !(packet.message inside {
            SidebandMsgLinkMgmtAdapter0RspLinkReset, SidebandMsgLinkMgmtAdapter0RspDisable}))
      return;
    if (packet.direction == SidebandDirectionFromRemote) begin
      let_path_shut();
      return;
    end
    if (!has_answered()) answered_at = $realtime;
    if (rdi_stall_began > packet.start_time)
      situation_log::note("stall_during_exit_answer");

    // Smallest distance that is possible with one clock for all interfaces
    if (rdi_stall_began == packet.start_time)
      situation_log::note("stall_with_exit_answer");
  endfunction

  // Words that arrived before that moment must still be delivered
  local function void let_path_shut_since(realtime moment);
    path_may_shut = 1;
    foreach (upward[i]) upward[i].may_be_lost |= upward[i].arrival >= moment;
  endfunction

  // Adapter decodes the remote's answer before its last beat is on the pins
  local function void let_path_shut();
    let_path_shut_since($realtime - cfg.crossing_time());
  endfunction

  local function void check_down(layer_flit actual);
    bit is_expected = downward.size() != 0 &&
                      downward[0].word.data == actual.data;
    `AGENT_CHECK_RULE(AdapterDataWordDownCorrect, is_expected,
                ("expected %s, actual %s", describe_next(downward),
                 actual.convert2string()))
    if (is_expected && cfg.passes_words_at_once)
      `AGENT_CHECK_RULE(AdapterDataWordDownAtOnce, downward[0].arrival == $realtime,
                  ("expected the word on RDI in its clock on FDI, %s",
                   describe_wait(downward[0])))
    if (downward.size() != 0) void'(downward.pop_front());
    words_down += is_expected;
  endfunction

  // "The Adapter forwards pl_error to the Protocol Layer such that it is
  // pipeline matched to the data bus". So an error that is skipped is lost
  local function void pass_over(layer_flit actual);
    bit is_known;

    // Error may be lost while the receiver opens. This design forwards an
    // error in the same clock or not at all, so an older error is lost if a
    // newer one has just arrived
    while (cfg.passes_words_at_once && upward.size() > 1 &&
           upward[0].is_excused && upward[0].arrival < $realtime) lose_first();

    // Word without a sender replaces the next one and doesn't affect the
    // words behind it
    foreach (upward[i]) is_known |= is_same(upward[i].word, actual);
    while (is_known && (!is_same(upward[0].word, actual) ||
                        has_twin_now(actual)) &&
           (upward[0].may_be_lost && upward.size() > 1 ||
            upward[0].word.has_error)) begin
      if (!upward[0].may_be_lost)
        `AGENT_CHECK_RULE(AdapterDataErrorUpForwarded, 0,
                    ("expected %s, actual %s", describe_next(upward),
                     actual.convert2string()))
      lose_first();
    end
  endfunction

  // Many words have the same bytes, and errors can't be told apart. An older
  // error is lost if the present word or error arrived in this clock
  local function bit has_twin_now(layer_flit actual);
    return cfg.passes_words_at_once && upward.size() > 1 &&
           upward[0].word.has_error && upward[0].arrival < $realtime &&
           upward[$].arrival == $realtime &&
           upward[$].word.has_error == actual.has_error &&
           is_same(upward[$].word, actual);
  endfunction

  // Adapter "must discard the corresponding Flit", but not its error
  local function bit is_same(layer_flit expected, layer_flit actual);
    if (actual.is_error_alone) return expected.has_error;
    return !expected.is_error_alone && expected.data == actual.data;
  endfunction

  local function void check_lone_error(layer_flit actual);
    bit is_expected;
    pass_over(actual);
    is_expected = upward.size() != 0 && upward[0].word.has_error;
    `AGENT_CHECK_RULE(AdapterDataErrorUpForwarded, is_expected,
                ("expected %s, actual %s", describe_next(upward),
                 actual.convert2string()))
    if (!is_expected) return;
    check_moment();
    void'(upward.pop_front());
  endfunction

  local function void check_moment();
    if (cfg.passes_words_at_once)
      `AGENT_CHECK_RULE(AdapterDataWordUpAtOnce, upward[0].arrival == $realtime,
                  ("expected it on FDI in its clock on RDI, %s",
                   describe_wait(upward[0])))
  endfunction

  // Word with an error must not be passed up as a good one
  local function void check_up(layer_flit actual);
    bit is_expected;
    pass_over(actual);
    is_expected = upward.size() != 0 && upward[0].word.data == actual.data;
    `AGENT_CHECK_RULE(AdapterDataWordUpCorrect, is_expected,
                ("expected %s, actual %s", describe_next(upward),
                 actual.convert2string()))
    if (upward.size() == 0) return;
    if (is_expected && (upward[0].word.has_error || actual.has_error)) begin
      `AGENT_CHECK_RULE(AdapterDataWordUpMarkedBad,
                  actual.has_error == upward[0].word.has_error,
                  ("expected pl_error 0b%0b with the word, actual 0b%0b",
                   upward[0].word.has_error, actual.has_error))
      if (upward[0].word.has_error)
        `AGENT_CHECK_RULE(AdapterDataErrorUpForwarded, actual.has_error,
                    ("expected the error of %s, actual none",
                     describe_next(upward)))
    end
    if (is_expected) check_moment();
    void'(upward.pop_front());
    words_up += is_expected;
    words_after_answer += is_expected && is_held_open();
  endfunction

  local function string describe_wait(waiting_word_s waiting);
    return $sformatf("actual %0.3f ns later, a rule of this design",
                     ($realtime - waiting.arrival) / 1ns);
  endfunction

  local function string describe_next(ref waiting_word_s waiting[$]);
    if (waiting.size() == 0) return "no word";
    return waiting[0].word.convert2string();
  endfunction

  // Words still in the Adapter are lost with the link, though some may still
  // reach FDI after a LinkError
  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (has_answered() && !is_active(link.rdi))
      let_path_shut_since(item.past_time);
    if (has_left_early && !is_active(link.rdi)) forget_exit();
    if (!is_link_down(link.rdi)) return;
    if (is_active(from) && link.rdi inside {StatusLinkReset, StatusDisabled})
      judge_words_down(item.past_time);
    lost_down += downward.size();
    lost_in_state += downward.size();
    downward.delete();
    if (link.rdi == StatusLinkError)
      foreach (upward[i]) upward[i].may_be_lost = 1;
  endfunction

  // Adapter has accepted these words with pl_trdy. RDI leaves Active only
  // after the Adapter has acknowledged its stall, so only LinkError can cut
  // them off. An Adapter that stores words may still hold some then
  local function void judge_words_down(realtime left_at);
    int unsigned missing = 0;
    if (!cfg.passes_words_at_once) return;
    foreach (downward[i]) missing += downward[i].arrival < left_at;
    `AGENT_CHECK_RULE(AdapterDataWordsDownBeforeExit, missing == 0,
                ("expected every word on RDI that FDI took before the exit, %s",
                 $sformatf("actual %0d lost", missing)))
  endfunction

  // Retrain keeps the link, so the Protocol Layer counts each word with
  // pl_trdy as sent. FDI has to go down after a word is lost
  local function void judge_words_before_retrain(realtime left_at);
    int unsigned missing = lost_in_state;
    if (!cfg.passes_words_at_once) return;
    foreach (downward[i]) missing += downward[i].arrival < left_at;
    `AGENT_CHECK_RULE(AdapterDataWordsDownBeforeRetrain, missing == 0,
                ("expected every word on RDI that FDI took before Retrain, %s",
                 $sformatf("actual %0d lost", missing)))
  endfunction

  virtual function void note_fdi_event(layer_event item);
    if (item.kind == LayerEventReceiverOpened) begin
      receiver_is_shut = 0;
      receiver_is_open = 1;
    end
    if (item.kind != LayerEventReceiverClosing) return;
    receiver_is_shut = 1;
    receiver_is_open = 0;

    // Excused errors are removed here, so that they can't match an error of the
    // next opening
    while (upward.size() != 0 && upward[0].is_excused) lose_first();
    if (has_to_stay_open()) return;

    // Pin fell after the previous clock, and the Adapter drops what arrives
    // from then on
    while (upward.size() != 0 && upward[$].arrival > item.past_time) begin
      void'(upward.pop_back());
      lost_up++;
    end
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (link.fdi inside {StatusLinkReset, StatusDisabled} &&
        is_active(from))
      `AGENT_CHECK_RULE(AdapterDataWordsUpBeforeExit, count_owed_words() == 0,
                  ("expected every word from before the exit was agreed, %s",
                   $sformatf("actual %0d lost", count_owed_words())))
    if (is_active(from) && link.fdi == StatusRetrain)
      judge_words_before_retrain(item.past_time);
    lost_in_state = 0;
    if (is_active(from) && !is_active(link.fdi)) note_lost_errors();
    if (!is_link_down(link.fdi)) return;
    forget_upward();
    has_left_early = is_active(from) && is_active(link.rdi) &&
                     is_held_open() && rdi_vif.lp_linkerror === 0;
    if (!has_left_early) forget_exit();
  endfunction

  // Error that is still missing when the link leaves Active is lost, as the
  // PHY sends nothing more before the Retrain that follows
  protected virtual function void note_lost_errors();
    foreach (upward[i])
      if (upward[i].word.has_error && !upward[i].may_be_lost)
        `AGENT_CHECK_RULE(AdapterDataErrorUpForwarded, 0,
                    ("expected %s before FDI left Active, actual none",
                     upward[i].word.convert2string()))
  endfunction

  local function int unsigned count_owed_words();
    count_owed_words = 0;
    foreach (upward[i]) count_owed_words += !upward[i].may_be_lost;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("rule_excused", $sformatf(
        "%s excused %0d", rule_id(AdapterDataErrorUpForwarded),
        errors_excused), UVM_LOW)
    if (words_after_answer != 0)
      `uvm_info("words_after_answer", $sformatf("%0d", words_after_answer),
                UVM_LOW)
    if (words_in_stall != 0)
      `uvm_info("words_in_stall", $sformatf("%0d", words_in_stall), UVM_LOW)
    `uvm_info("words", $sformatf("down %0d lost %0d, up %0d lost %0d",
                                 words_down, lost_down, words_up, lost_up),
              UVM_LOW)
  endfunction

  protected virtual function void check_end();
    if (!is_active(link.fdi)) return;
    `AGENT_CHECK_RULE(AdapterDataWordsDownAllSent, downward.size() == 0,
                ("expected every word on RDI, actual %0d missing",
                 downward.size()))
    `AGENT_CHECK_RULE(AdapterDataWordsUpAllSent, count_owed_words() == 0,
                ("expected every word on FDI, actual %0d missing",
                 count_owed_words()))
  endfunction
endclass
