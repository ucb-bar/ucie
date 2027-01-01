// While a die is in LinkReset or Disabled its remote tries to train, or
// software writes a start and withdraws it. Once RDI is back in Reset neither
// of these may start a training. Only a new request of the Adapter does. The
// testbench sends it in the Adapter's place, so that no other trigger can come
// first.
class ucie_old_trigger_vseq extends ucie_link_vseq;
  // Cycles of the 800 MHz clock after which a remote without an answer gives
  // up, in place of the 8 ms of the spec, and the time limit for this
  localparam int      SHORT_WAIT   = 4000;
  localparam realtime GIVE_UP_TIME = 20us;

  // Code for no state request
  localparam logic [3:0] NOP = '0;

  // Time for a pattern or a written bit to reach the PHY's state machine
  localparam realtime FOLLOW_TIME = 1us;
  localparam realtime LEAVE_LIMIT = 50us;
  localparam realtime QUIET_TIME  = 20us;
  localparam realtime LOOK_TIME   = 10ns;
  localparam int      SOME_WORDS  = 64;

  `uvm_object_utils(ucie_old_trigger_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    link_down_e downs [] = '{LinkDownReset, LinkDownDisabled};
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words = SOME_WORDS;
    foreach (downs[i]) begin
      if (links_up() && runs("start")) rest_through(downs[i], 0);
      if (links_up() && runs("pattern")) rest_through(downs[i], 1);
    end
  endtask

  local task rest_through(link_down_e down, bit by_remote);
    int                die         = $urandom_range(NUM_DIES - 1);
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    string             description = by_remote ? "a pattern of the remote" :
                                          "a start that was taken back";
    `uvm_info("old_trigger_test", $sformatf("%s in %s through %s",
      ucie_env_cfg::die_name(die), rest_state(down).name(), description), UVM_LOW)
    reset_link(die, down);
    #(DOWN_REST);
    check_states(die, rest_state(down));
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    if (by_remote) train_alone(NUM_DIES - 1 - die);
    else begin
      start_on(die, ucie_start_seq::type_id::create("start"));
      #(FOLLOW_TIME);
      start_on(die, ucie_leave_reset_seq::type_id::create("take_back"));
    end
    #(FOLLOW_TIME);
    check_states(die, rest_state(down));
    leave_down(die, description);
    ask_anew(die, description);
    phy_log_vif.ask_no_more();
    request(die, LinkDownStays);
    hold_in_reset();
    train_links(1);
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (check_link_up({"again after ", description})) send_traffic();
  endtask

  local task train_alone(int die);
    ucie_link_down_seq over     = ucie_link_down_seq::type_id::create("over");
    virtual link_if    link_vif = cfg.link_cfg[die].link_vif;
    realtime           start    = $realtime;
    bit                has_trained;
    set_training_time(die, SHORT_WAIT);
    fork begin
      fork
        begin
          @(posedge link_vif.tx_sb_clk);
          has_trained = 1;
        end
        begin
          start_on(die, ucie_start_seq::type_id::create("start"));
          #(start_limit(die));
        end
      join_any
      disable fork;
    end join
    if (!has_trained)
      `uvm_error("old_trigger_case", "expected a pattern of the remote")
    #(FOLLOW_TIME);
    over.field = "link_training";
    over.limit = GIVE_UP_TIME;
    start_on(die, over);
    restore_training_time(die);
  endtask

  // Sends only the request that leaves the state, and no new one after it
  local task leave_down(int die, string description);
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    realtime           start       = $realtime;
    realtime           quiet       = start_limit(die) + QUIET_TIME;
    phy_log_vif.ask_for(FdiStateActive);
    while (rdi_state(die) != FdiStateReset && $realtime - start < LEAVE_LIMIT)
      #(CYCLE);
    phy_log_vif.ask_for(NOP);
    if (rdi_state(die) != FdiStateReset)
      `uvm_error("old_trigger_leaves", $sformatf(
        "expected RDI of %s in RESET on the request for Active, it is in %s",
        ucie_env_cfg::die_name(die), rdi_state(die).name()))
    start = $realtime;
    while (phy_log_vif.ltsm_state === 5'(LtsmStateReset) && $realtime - start < quiet)
      #(LOOK_TIME);
    if (phy_log_vif.ltsm_state !== 5'(LtsmStateReset))
      `uvm_error("old_trigger_trains", $sformatf(
        {"expected %s to stay in RESET after %s, it went to state 0x%0h %0.2f ",
         "us after RDI came back"}, ucie_env_cfg::die_name(die), description,
        phy_log_vif.ltsm_state, ($realtime - start) / 1us))
  endtask

  // Request sent now has to have an effect
  local task ask_anew(int die, string description);
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    realtime           start       = $realtime;
    if (phy_log_vif.ltsm_state !== 5'(LtsmStateReset)) return;
    phy_log_vif.ask_for(FdiStateActive);
    while (phy_log_vif.ltsm_state === 5'(LtsmStateReset) &&
           $realtime - start < start_limit(die)) #(LOOK_TIME);
    if (phy_log_vif.ltsm_state !== 5'(LtsmStateSbinit))
      `uvm_error("new_request_starts_training", $sformatf(
        "expected %s to train on a new request after %s, it is in state 0x%0h",
        ucie_env_cfg::die_name(die), description, phy_log_vif.ltsm_state))
  endtask
endclass
