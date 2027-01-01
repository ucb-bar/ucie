typedef enum int {
  ProtocolWordDownCorrect,
  ProtocolWordDownFreshAfterLinkReset,
  ProtocolWordDownFreshAfterDisabled,
  ProtocolWordDownFreshAfterLinkError,
  ProtocolWordAcceptedAsItTransfers,
  ProtocolWordDownTransfersEventually,
  ProtocolWordUpCorrect,
  ProtocolWordUpBeforeActive,
  ProtocolWordUpFreshAfterLinkReset,
  ProtocolWordUpFreshAfterDisabled,
  ProtocolWordUpFreshAfterLinkError,
  ProtocolWordUpAllDelivered,
  ProtocolWordBadDropped
} protocol_word_rule_e;

// Every word passes the block once, unchanged and in order. Words may only be
// lost when the link goes down, and lost words must not appear later. A word
// received before that still has to be delivered, because the user accepts
// every received word.
class protocol_word_scoreboard extends protocol_checker #(protocol_word_rule_e);
  `uvm_component_utils(protocol_word_scoreboard)

  typedef struct {
    word_t word;
    bit    may_be_lost;
    bit    is_bad;
    bit    came_before_active;
  } waiting_word_s;

  local word_t downward[$];
  local waiting_word_s upward[$];

  // From the start of a link down until the receiver was closed and opened
  // again, as the block may have closed its receive path for that time
  local bit receiver_is_unsure;
  local bit receiver_was_shut;

  // Lowest state of the link since the last word of a direction
  local logic [3:0] down_before_word_down;
  local logic [3:0] down_before_word_up;

  local int unsigned taken_down;
  local int unsigned moved_down;
  local int unsigned lost_down;
  local int unsigned arrived_up;
  local int unsigned delivered_up;
  local int unsigned lost_up;
  local int unsigned bad_up;

  // Counted since the last reset, so a scoreboard that receives no words after
  // it fails
  local int unsigned judged_down;
  local int unsigned judged_up;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(protocol_word_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    super.restart();
    lose_downward();
    lose_upward();
    receiver_is_unsure = 0;
    receiver_was_shut = 0;
    down_before_word_down = StatusReset;
    down_before_word_up = StatusReset;
    judged_down = 0;
    judged_up = 0;
  endfunction

  local function void lose_downward();
    lost_down += downward.size();
    downward.delete();
  endfunction

  local function void lose_upward();
    foreach (upward[i])
      if (upward[i].is_bad) bad_up++;
      else lost_up++;
    upward.delete();
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    if (loses_words(now.fdi.pl_state_sts)) begin
      if (!loses_words(past.fdi.pl_state_sts)) lose_downward();
      receiver_is_unsure = 1;
      receiver_was_shut = 0;
      down_before_word_down = now.fdi.pl_state_sts;
      down_before_word_up = now.fdi.pl_state_sts;
    end else if (receiver_is_unsure) begin
      if (is_receiver_shut(now.fdi)) receiver_was_shut = 1;
      if (receiver_was_shut && now.fdi.lp_rx_active_sts) begin
        receiver_is_unsure = 0;
        check_all_up();
        lose_upward();
      end
    end
  endfunction

  virtual function void check_transmit_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s past_words,
      protocol_words_s words);
    bit is_taken = now.user.word_valid && now.user.word_ready;
    bit is_moved = moves_word(now.fdi);
    if (is_taken) begin
      taken_down++;
      downward.push_back(words.user);
    end

    // Only the word that the user offers in this clock may be transferred, so a
    // withdrawn word can't appear later. A user may also keep its word while
    // the link is down, and the word is then sent on the next link.
    if (is_taken || is_moved)
      `AGENT_CHECK_RULE(ProtocolWordAcceptedAsItTransfers, is_taken == is_moved,
                  ("expected the user's word taken as FDI takes it, %s",
                   $sformatf("actual 0b%0b and 0b%0b", is_taken, is_moved)))
    if (is_moved) judge_down(words.fdi);
    await(ProtocolWordDownTransfersEventually,
          now.fdi.pl_state_sts == StatusActive && !now.fdi.pl_stallreq &&
          !now.fdi.lp_stallack && now.user.word_valid, is_moved,
          "the user's word to move in Active");
  endfunction

  local function void judge_down(word_t actual);
    bit is_right = downward.size() != 0 && downward[0] === actual;
    protocol_word_rule_e rule = ProtocolWordDownCorrect;
    case (down_before_word_down)
      StatusLinkReset: rule = ProtocolWordDownFreshAfterLinkReset;
      StatusDisabled:  rule = ProtocolWordDownFreshAfterDisabled;
      StatusLinkError: rule = ProtocolWordDownFreshAfterLinkError;
      default:         ;
    endcase
    down_before_word_down = StatusReset;
    `AGENT_CHECK_RULE(rule, is_right,
                ("expected %s, actual 0x%032h", describe_down(), actual))
    if (downward.size() != 0) void'(downward.pop_front());
    moved_down += is_right;
    judged_down++;
  endfunction

  local function string describe_down();
    if (downward.size() == 0) return "no word";
    return $sformatf("0x%032h", downward[0]);
  endfunction

  virtual function void check_receive_clock(protocol_pins_s past,
                                            protocol_pins_s now,
                                            protocol_words_s words);
    bit is_down = loses_words(now.fdi.pl_state_sts);
    if (now.fdi.pl_valid && (is_receiver_active(now.fdi) || is_down)) begin
      arrived_up += !now.fdi.pl_error;
      upward.push_back('{word: words.fdi, is_bad: now.fdi.pl_error,
                         came_before_active: !is_active(now.fdi.pl_state_sts),
                         may_be_lost: now.fdi.pl_error || is_down});
    end
    if (now.user.received_valid) judge_up(words.user);
  endfunction

  local function void judge_up(word_t actual);
    bit is_right;
    protocol_word_rule_e rule;
    while (upward.size() != 0 && upward[0].may_be_lost &&
           upward[0].word !== actual) drop_first_up();
    is_right = upward.size() != 0 && upward[0].word === actual;
    judged_up++;

    // Evaluated once for each word, as the call clears the recorded state
    rule = choose_rule_up();
    `AGENT_CHECK_RULE(rule, is_right,
                ("expected %s, actual 0x%032h, which is %s", describe_up(),
                 actual, describe_place(actual)))
    if (upward.size() == 0) return;
    if (is_right)
      `AGENT_CHECK_RULE(ProtocolWordBadDropped, !upward[0].is_bad,
                  ("expected a word with pl_error dropped, actual delivered"))
    void'(upward.pop_front());
    delivered_up += is_right;
  endfunction

  // Rule that this word covers in addition to the order
  local function protocol_word_rule_e choose_rule_up();
    choose_rule_up = ProtocolWordUpCorrect;
    if (upward.size() != 0 && upward[0].came_before_active)
      choose_rule_up = ProtocolWordUpBeforeActive;
    case (down_before_word_up)
      StatusLinkReset: choose_rule_up = ProtocolWordUpFreshAfterLinkReset;
      StatusDisabled:  choose_rule_up = ProtocolWordUpFreshAfterDisabled;
      StatusLinkError: choose_rule_up = ProtocolWordUpFreshAfterLinkError;
      default:         ;
    endcase

    // Word from before the exit gives no evidence for the words after it
    if (!receiver_is_unsure) down_before_word_up = StatusReset;
  endfunction

  local function void drop_first_up();
    if (upward[0].is_bad) begin
      void'(evaluate(ProtocolWordBadDropped, 1));
      bad_up++;
    end else lost_up++;
    void'(upward.pop_front());
  endfunction

  local function string describe_up();
    if (upward.size() == 0) return "no word";
    return $sformatf("0x%032h", upward[0].word);
  endfunction

  local function string describe_place(word_t actual);
    foreach (upward[i])
      if (upward[i].word === actual) return $sformatf("%0d words later", i);
    return "none of those that wait";
  endfunction

  local function int unsigned count_owed();
    count_owed = 0;
    foreach (upward[i]) count_owed += !upward[i].may_be_lost;
  endfunction

  // Also called before the words of an old link are discarded
  local function void check_all_up();
    `AGENT_CHECK_RULE(ProtocolWordUpAllDelivered, count_owed() == 0,
                ("expected every word at the user, actual %0d missing",
                 count_owed()))
  endfunction

  virtual function void check_end();
    check_all_up();
    if (judged_down == 0 || judged_up == 0)
      `uvm_error("no_words_at_end", $sformatf(
          {"expected words both ways after the last reset, ",
           "actual %0d down %0d up"},
          judged_down, judged_up))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("words", $sformatf("down %0d taken %0d moved %0d lost, %s",
                                 taken_down, moved_down, lost_down,
                                 $sformatf("up %0d good %0d delivered %0d %s",
                                           arrived_up, delivered_up, lost_up,
                                           $sformatf("lost %0d bad", bad_up))),
              UVM_LOW)
  endfunction
endclass
