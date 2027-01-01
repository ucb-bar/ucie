// One die requests LinkReset or Disabled when its remote isn't active yet, and
// then the training fails. The request belongs to the link that never came up,
// so the next training has to end in a link that stays up.
class ucie_failed_down_vseq extends ucie_link_vseq;
  // Cycles of the 800 MHz clock that replace the 8 ms of the spec. With a gated
  // clock software sweeps both edge selects in one state, which takes up to 30
  // us.
  localparam int          WAIT_CYCLES = 32000;

  // Every time may be exceeded by half, for the state and for the exit from it
  localparam realtime LONGEST   = 3 * WAIT_CYCLES * CYCLE;
  localparam realtime LOOK_TIME = 10ns;

  // Longer than `link_error_min_cycles`
  localparam realtime ERROR_TIME = 12us;
  localparam realtime STAY_TIME  = 5us;
  localparam int      SOME_WORDS = 64;

  // Answer that makes the remote active
  localparam logic [15:0] ACTIVE_ANSWER = 16'h0201;

  `uvm_object_utils(ucie_failed_down_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    num_words = SOME_WORDS;
    for (int die = 0; die < NUM_DIES; die++) shorten_waits(die);
    cfg.state_time = WAIT_CYCLES * CYCLE;
    for (int die = 0; die < NUM_DIES; die++) begin
      fail_with(die, LinkDownReset);
      fail_with(die, LinkDownDisabled);
    end
  endtask

  local task shorten_waits(int die);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    seq.cycles = WAIT_CYCLES;
    start_on(die, seq);
    set_training_time(die, WAIT_CYCLES);
  endtask

  local task fail_with(int die, link_down_e down);
    int             other    = NUM_DIES - 1 - die;
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    hold_in_reset();

    // Checkers don't receive the answer that is held back
    foreach (cfg.log[i]) cfg.log[i].cut_off = 1;
    link_vif.hold_packets(
      sb_packet::match_message(sb_packet::OP_MSG, ACTIVE_ANSWER),
      sb_packet::message_bits());
    link_vif.sb_let_pass = 1;
    fork
      train_links(1);
      begin
        ask_too_early(die, down);
        cfg.link_cfg[die].start_cut();
        start_on(die, ucie_hold_reset_seq::type_id::create("hold"));
        cfg.link_cfg[die].end_cut();
        link_vif.lose_packets();
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    request(die, LinkDownStays);
    wait_given_up(other);
    link_vif.release_packets();
    foreach (cfg.log[i]) cfg.log[i].cut_off = 0;
    start_again(die, down);
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask

  // Request has to reach the remote before the training fails
  local task ask_too_early(int die, link_down_e down);
    int             other    = NUM_DIES - 1 - die;
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    realtime        start    = $realtime;
    while (!(link_vif.sb_stopped && rdi_state(die) == FdiStateActive) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    p_sequencer.m_down_checker[die].note_held_answer();
    request(die, down);
    while (!cfg.log[other].arrived_since(message("Req", down), start) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    `uvm_info("failed_down", $sformatf(
      "%s requested %s with its remote in %s", ucie_env_cfg::die_name(die),
      rest_state(down).name(), rdi_state(other).name()), UVM_LOW)
    if (!cfg.log[other].arrived_since(message("Req", down), start) ||
        rdi_state(other) == FdiStateActive)
      `uvm_error("unknown_link_down_case", "expected the request ahead of an active remote")
  endtask

  local task wait_given_up(int die);
    ucie_status_field_seq training =
      ucie_status_field_seq::type_id::create("training");
    realtime start = $realtime;
    training.field = "link_training";
    do start_on(die, training);
    while (training.value && $realtime - start < LONGEST);
    if (training.value)
      `uvm_error("stays_behind_request", $sformatf(
        "expected %s to give up within %0.0f us", ucie_env_cfg::die_name(die),
        LONGEST / 1us))
  endtask

  // Die that wasn't reset starts first and thereby leaves LinkError
  local task start_again(int die, link_down_e down);
    int          other = NUM_DIES - 1 - die;
    int unsigned earlier [NUM_DIES];
    realtime     start;
    #(ERROR_TIME);
    start = $realtime;
    foreach (earlier[i]) earlier[i] = p_sequencer.m_down_checker[i].count(down);
    fork
      serve_die(other, 1);
      begin
        #(ERROR_TIME);
        serve_die(die, 1);
      end
    join
    check_rate();
    #(STAY_TIME);
    foreach (earlier[i]) begin
      check_states(i, FdiStateActive);
      if (cfg.log[i].sent_since(message("Rsp", down), start) ||
          p_sequencer.m_down_checker[i].count(down) != earlier[i])
        `uvm_error("old_request", $sformatf(
          "expected %s to drop the request for %s of the failed training",
          ucie_env_cfg::die_name(i), rest_state(down).name()))
    end
    if (links_up()) send_traffic();
  endtask

  // Conditional expression with two strings of different length would pad the
  // shorter one
  local static function string message(string kind, link_down_e down);
    if (down == LinkDownReset) return {"LinkMgmt.Adapter0.", kind, ".LinkReset"};
    return {"LinkMgmt.Adapter0.", kind, ".Disable"};
  endfunction
endclass
