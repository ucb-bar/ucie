// Link ends in each possible way, stays down, and comes back slower or on
// fewer Lanes than the one before it. Neither the rate nor the width of the new
// link may show state of the old one.
class ucie_next_link_vseq extends ucie_link_vseq;
  typedef enum int {
    LinkLeftByReset, LinkLeftByDisable, LinkLeftByError, LinkLeftByTrainError,
    LinkLeftByController
  } link_left_by_e;

  localparam realtime     LOOK_TIME   = 10ns;

  // Long enough for an unrequested training to show
  localparam realtime     DOWN_TIME   = 20us;
  localparam int          SOME_WORDS  = 64;
  localparam logic [15:0] RETRAIN_REQ = 16'hC501;

  local rate_e rate_now;

  // Cycles of the 800 MHz clock that replace the 8 ms of the spec
  local int    wait_cycles;

  `uvm_object_utils(ucie_next_link_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    link_left_by_e ways [] = '{LinkLeftByReset, LinkLeftByDisable, LinkLeftByError,
                       LinkLeftByTrainError, LinkLeftByController};
    rate_now = cfg.rate;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words = SOME_WORDS;
    ways.shuffle();
    foreach (ways[i]) begin
      if (runs("slower"))   come_back(ways[i], 0);
      if (runs("narrower")) come_back(ways[i], 1);
    end
    if (runs("retrain") && links_up()) lose_retrain();
  endtask

  virtual function rate_e expected_rate();
    return rate_now;
  endfunction

  protected virtual task train_links(bit again);
    ucie_trainer_seq trainers [NUM_DIES];
    foreach (trainers[i]) begin
      trainers[i] = ucie_trainer_seq::type_id::create(
      $sformatf("trainers[%0d]", i));
      trainers[i].target_rate = rate_now;
    end
    run_trainers(trainers, !again);
  endtask

  // Next link starts from the full rate and all Lanes again
  local task come_back(link_left_by_e left_by, bit narrower);
    int    die         = $urandom_range(NUM_DIES - 1);
    int    lane        = $urandom_range(UCIE_LANES - 1);
    string description = $sformatf("%s after %s", narrower ? "narrower" : "slower",
                             left_by.name());
    if (!links_up()) return;
    `uvm_info("next_link", {"a link that is ", description}, UVM_LOW)
    leave(left_by, die);
    if (narrower) cfg.link_cfg[die].link_vif.open_lanes(1 << lane);
    else rate_now = Rate4;
    train_links(1);
    check_new_link(description, narrower ? UCIE_LANES / 2 : UCIE_LANES);
    cfg.link_cfg[die].link_vif.open_lanes('0);
    rate_now = cfg.rate;
    if (!links_up()) return;
    hold_in_reset();
    train_links(1);
    check_new_link({"whole again after one ", description}, UCIE_LANES);
  endtask

  local task check_new_link(string description, int lanes);
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    check_rate();
    if (!check_link_up(description)) return;
    foreach (cfg.log[i])
      if ($countones(cfg.log[i].tx_lanes()) != lanes)
        `uvm_error("next_link_width", $sformatf(
          "expected %0d Lanes out of %s %s, actual %0d", lanes,
          ucie_env_cfg::die_name(i), description,
          $countones(cfg.log[i].tx_lanes())))
    send_traffic();
  endtask

  local task leave(link_left_by_e left_by, int die);
    case (left_by)
      LinkLeftByReset:   reset_link(die, LinkDownReset);
      LinkLeftByDisable: reset_link(die, LinkDownDisabled);
      LinkLeftByError:   raise_error(die);
      LinkLeftByTrainError: begin
        hold_in_reset();
        foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.open_lanes('1);
        train_in_vain("no Lane whole");
        foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.open_lanes('0);
      end
      default: begin
        hold_in_reset();
        return;
      end
    endcase
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    rest();
    request(die, LinkDownStays);
    if (left_by == LinkLeftByTrainError) hold_in_reset();
  endtask

  local task raise_error(int die);
    ucie_protocol_seq protocol = ucie_protocol_seq::type_id::create("protocol");
    realtime          start    = $realtime;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    protocol.error = 1;
    start_on(die, protocol);
    while (!(in_error(0) && in_error(1)) && $realtime - start < DOWN_LIMIT)
      #(LOOK_TIME);
    foreach (cfg.log[i]) check_states(i, FdiStateLinkError);
  endtask

  local function bit in_error(int die);
    return rdi_state(die) == FdiStateLinkError &&
           p_sequencer.m_fdi_monitor[die].status == FdiStateLinkError;
  endfunction

  // No die starts here, so the link has to stay down
  local task rest();
    #(DOWN_TIME);
    foreach (cfg.log[i]) begin
      ltsm_state_e state = ltsm_state_e'(cfg.phy_log_vif[i].ltsm_state);
      if (!(state inside {LtsmStateReset, LtsmStateTrainError}))
        `uvm_error("next_link_alone", $sformatf(
          "expected no training without a new start, %s is in %s",
          ucie_env_cfg::die_name(i), state.name()))
      p_sequencer.life[i].stays_down();
    end
  endtask

  // Request that begins a retrain is lost, so both dies stay in PHYRETRAIN
  // until their timeout
  local task lose_retrain();
    int             die      = $urandom_range(NUM_DIES - 1);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    wait_cycles = short_state_cycles();
    for (int i = 0; i < NUM_DIES; i++) shorten_waits(i);
    cfg.state_time = wait_cycles * CYCLE;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    link_vif.drop_packets(
      sb_packet::match_message(sb_packet::OP_MSG, RETRAIN_REQ),
      sb_packet::message_bits());
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), 1);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), 0);
      begin
        realtime start = $realtime;
        while (!both_failed() && $realtime - start < cfg.train_limit)
          #(LOOK_TIME);
        check_both_failed("after a retrain that lost its request");
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    if (link_vif.sb_dropped == 0)
      `uvm_error("next_link_case", "expected a lost request for the retrain")
    link_vif.release_packets();
    hold_in_reset();
    train_links(1);
    check_new_link("after a retrain that failed", UCIE_LANES);
  endtask

  local task shorten_waits(int die);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    seq.cycles = wait_cycles;
    start_on(die, seq);
    set_training_time(die, wait_cycles);
  endtask
endclass
