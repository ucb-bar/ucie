typedef enum int {
  ProtocolOfferWordHeld,
  ProtocolOfferHeldUntilAccepted,
  ProtocolOfferEndsWithActive,
  ProtocolOfferEndsAfterCrossing,
  ProtocolOfferNoOfferAfterExitInStall,
  ProtocolOfferNoNewWordInStall
} protocol_offer_rule_e;

// Checks when the block may offer a word, and that an offered word doesn't
// change
class protocol_offer_checker extends protocol_checker #(protocol_offer_rule_e);
  `uvm_component_utils(protocol_offer_checker)

  // Block samples the stall request with a flop, and may start a word in
  // the clock before the request and in the clock of the request
  localparam int unsigned STALL_REACTION_CLOCKS = 2;

  // The other clocks may sample the new state before the control clock has
  // recorded when and how Active ended
  local bit exit_is_known;
  local bit left_in_stall;

  // States that the transmitter may still act on, which are Active, not Active,
  // and no stall request
  local crossing_round active_round;
  local crossing_round pause_round;
  local crossing_round free_round;

  // Slow transmit clock may have no edge between two stalls, so the control
  // clock records the end of the previous one
  local bit stall_was_over;
  local bit in_stall;
  local bit stall_is_answered;
  local int unsigned stall_clocks;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    active_round = crossing_round::type_id::create("active_round");
    pause_round = crossing_round::type_id::create("pause_round");
    free_round = crossing_round::type_id::create("free_round");
  endfunction

  virtual function string rule_name(protocol_offer_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    super.restart();
    exit_is_known = 1;
    active_round.edges = cfg.m_fdi_agent_cfg.crossing_edges;
    pause_round.edges = cfg.m_fdi_agent_cfg.crossing_edges;
    free_round.edges = cfg.m_fdi_agent_cfg.crossing_edges;
    active_round.clear();
    pause_round.clear();
    free_round.clear();
    left_in_stall = 0;
    stall_was_over = 1;
    in_stall = 0;
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    active_round.note_control_edge(is_active(now.fdi.pl_state_sts));
    pause_round.note_control_edge(!is_active(now.fdi.pl_state_sts));
    free_round.note_control_edge(!now.fdi.pl_stallreq);
    if (!now.fdi.pl_stallreq) stall_was_over = 1;
    if (is_active(now.fdi.pl_state_sts)) exit_is_known = 0;
    else if (!exit_is_known) begin
      exit_is_known = 1;
      left_in_stall = past.fdi.lp_stallack && now.fdi.lp_stallack;
    end

    // Transmit clock may stop with the edge that starts an offer
    if (cfg.has_separate_clocks()) judge_exit(past, now);
  endfunction

  virtual function void check_transmit_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s past_words,
      protocol_words_s words);
    bit is_up = is_active(past.fdi.pl_state_sts) &&
                is_active(now.fdi.pl_state_sts);
    active_round.note_transmit_edge(is_active(now.fdi.pl_state_sts));
    pause_round.note_transmit_edge(!is_active(now.fdi.pl_state_sts));
    free_round.note_transmit_edge(!now.fdi.pl_stallreq);
    if (is_up && offers_word(past.fdi) && !past.fdi.pl_trdy &&
        offers_word(now.fdi))
      `AGENT_CHECK_RULE(ProtocolOfferWordHeld,
                  words.fdi === past_words.fdi &&
                  now.fdi.lp_stream === past.fdi.lp_stream,
                  ("expected the same word until pl_trdy, actual 0x%h to 0x%h",
                   past_words.fdi, words.fdi))

    // State that ended immediately may still cause a late withdrawal of an
    // offer
    if (is_up && offers_word(past.fdi) && !past.fdi.pl_trdy &&
        !(cfg.has_separate_clocks() && pause_round.is_lately()))
      `AGENT_CHECK_RULE(ProtocolOfferHeldUntilAccepted, offers_word(now.fdi),
                  ("expected the offer to stay until pl_trdy, actual %s",
                   describe_offer(now.fdi)))
    judge_exit(past, now);
    judge_stall(past, now);
  endfunction

  local function void judge_exit(protocol_pins_s past, protocol_pins_s now);
    bit is_quiet = !now.fdi.lp_valid && !now.fdi.lp_irdy;
    if (is_active(now.fdi.pl_state_sts) || !exit_is_known) return;
    if (left_in_stall)
      `AGENT_CHECK_RULE(ProtocolOfferNoOfferAfterExitInStall, is_quiet,
                  ("expected no offer after an exit inside a stall, actual %s",
                   describe_offer(now.fdi)))

    // No offer is allowed until the next Active, regardless of the states in
    // between
    if (cfg.has_separate_clocks()) begin
      if (!active_round.is_lately())
        `AGENT_CHECK_RULE(ProtocolOfferEndsAfterCrossing, is_quiet,
                    ("expected no offer after the round trip, actual %s",
                     describe_offer(now.fdi)))
      return;
    end
    if (is_active(past.fdi.pl_state_sts)) return;

    // Stall that began before LinkError may still end its handshake
    if (now.fdi.pl_state_sts == StatusLinkError && now.fdi.pl_stallreq &&
        !now.fdi.lp_stallack) return;
    `AGENT_CHECK_RULE(ProtocolOfferEndsWithActive, is_quiet,
                ("expected no offer from the second clock on, actual %s",
                 describe_offer(now.fdi)))
  endfunction

  local function string describe_offer(layer_pins_s pins);
    return $sformatf("lp_valid 0b%0b lp_irdy 0b%0b in %s", pins.lp_valid,
                     pins.lp_irdy, status_name(pins.pl_state_sts));
  endfunction

  // Counted from the clock in which the request rises
  local function void judge_stall(protocol_pins_s past, protocol_pins_s now);
    bit begins = offers_word(now.fdi) &&
                 (!offers_word(past.fdi) || moves_word(past.fdi));
    if (!is_active(now.fdi.pl_state_sts)) in_stall = 0;
    else if (now.fdi.pl_stallreq && stall_was_over) begin
      stall_was_over = 0;
      in_stall = 1;
      stall_is_answered = 0;
      stall_clocks = 0;
    end
    if (!in_stall) return;
    if (now.fdi.lp_stallack) stall_is_answered = 1;
    else if (stall_is_answered) begin
      in_stall = 0;
      return;
    end
    if (knows_of_stall(now))
      `AGENT_CHECK_RULE(ProtocolOfferNoNewWordInStall, !begins,
                  ("expected no word to begin in a stall, actual one after %0d",
                   stall_clocks))
    stall_clocks++;
  endfunction

  // With three clocks both edges of the request reach the transmitter late
  local function bit knows_of_stall(protocol_pins_s now);
    if (!cfg.has_separate_clocks())
      return stall_clocks >= STALL_REACTION_CLOCKS;
    return now.fdi.pl_stallreq && !free_round.is_lately();
  endfunction
endclass
