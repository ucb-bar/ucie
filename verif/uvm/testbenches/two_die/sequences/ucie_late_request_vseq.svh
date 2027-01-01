// Remote starts the training, and only then does the Adapter request
// Active, with RDI still in Reset. From then on the training also belongs to
// the Adapter, so a failure has to take RDI to LinkError. Without this report
// the Adapter would wait for a link that no die trains any more.
//
// Design's Adapter sends its request only at the end of a training, so the
// testbench sends it in its place, once in each state that needs no action of
// software.
class ucie_late_request_vseq extends ucie_link_vseq;
  localparam ltsm_state_e STATES [] = '{LtsmStateSbinit, LtsmStateParam, LtsmStateRepairClk,
                                        LtsmStateRepairMb};

  // Code that requests no state
  localparam logic [3:0] NOP        = '0;
  localparam realtime    LOOK_TIME  = 10ns;
  localparam int         MAX_IN_NS  = 200;
  localparam int         SOME_WORDS = 64;

  // Cycles of the 800 MHz clock that replace the 8 ms of the spec, and the
  // longest time for a state and its exit, each of which may be exceeded by
  // half
  local int      wait_cycles;
  local realtime longest;

  `uvm_object_utils(ucie_late_request_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    ltsm_state_e states [] = STATES;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words   = SOME_WORDS;
    wait_cycles = short_state_cycles();
    longest     = 3 * wait_cycles * CYCLE;
    for (int die = 0; die < NUM_DIES; die++) shorten_waits(die);
    cfg.state_time = wait_cycles * CYCLE;
    states.shuffle();
    foreach (states[i])
      if (links_up()) ask_in($urandom_range(NUM_DIES - 1), states[i]);
  endtask

  local task shorten_waits(int die);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    seq.cycles = wait_cycles;
    start_on(die, seq);
    set_training_time(die, wait_cycles);
  endtask

  local task ask_in(int die, ltsm_state_e state);
    int                other       = NUM_DIES - 1 - die;
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    `uvm_info("late_request", $sformatf(
      "%s requests Active in %s of a training that its remote started",
      ucie_env_cfg::die_name(die), state.name()), UVM_LOW)
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    hold_in_reset();
    phy_log_vif.ask_for(NOP);
    foreach (cfg.log[i])
      start_on(i, ucie_leave_reset_seq::type_id::create("leave"));
    fork
      serve_die(die, 0);
      serve_die(other, 1);
      begin
        ask_and_fail(die, state);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    phy_log_vif.ask_no_more();
    hold_in_reset();
    train_links(1);
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (check_link_up("again after a late request")) send_traffic();
  endtask

  // Remote's controller is reset, so the die runs into its own timeout
  local task ask_and_fail(int die, ltsm_state_e state);
    int                other       = NUM_DIES - 1 - die;
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    realtime           start       = $realtime;
    while (phy_log_vif.ltsm_state !== 5'(state) &&
           $realtime - start < cfg.train_limit) #(CYCLE);
    #($urandom_range(MAX_IN_NS) * 1ns);
    if (phy_log_vif.ltsm_state inside {5'(LtsmStateReset), 5'(LtsmStateTrainError)} ||
        phy_log_vif.rdi_state !== FdiStateReset || phy_log_vif.sw_start !== 1'b0)
      `uvm_error("late_request_case", $sformatf(
        {"expected a training without a start of its own and RDI in Reset, ",
         "it is in state 0x%0h with start %b and RDI in 0x%0h"}, phy_log_vif.ltsm_state,
        phy_log_vif.sw_start, phy_log_vif.rdi_state))
    phy_log_vif.ask_for(FdiStateActive);
    #($urandom_range(MAX_IN_NS) * 1ns);
    cfg.link_cfg[other].start_cut();
    start_on(other, ucie_hold_reset_seq::type_id::create("hold"));
    cfg.link_cfg[other].end_cut();
    start = $realtime;
    while (rdi_state(die) == FdiStateReset && $realtime - start < longest)
      #(LOOK_TIME);
    if (rdi_state(die) != FdiStateLinkError)
      `uvm_error("late_request_lost", $sformatf(
        {"expected RDI of %s in LinkError once the training that it requested ",
         "for in %s has failed, it is in %s"}, ucie_env_cfg::die_name(die),
        state.name(), rdi_state(die).name()))
    else
      `uvm_info("late_request", $sformatf(
        "%s was notified of the failure %0.2f us after the remote's reset",
        ucie_env_cfg::die_name(die), ($realtime - start) / 1us), UVM_LOW)
  endtask
endclass
