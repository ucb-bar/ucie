// Software allows the Physical Layer of one die more tries for a training, and
// its remote never answers. RDI has to stay in Reset between the tries, and
// goes to LinkError once the last of them has failed. With no more tries the
// first failure is the last. Afterwards the two dies have to train as usual.
class ucie_tries_vseq extends ucie_link_vseq;
  // Maximum time in one state of the training, in cycles of the 800 MHz clock
  localparam int WAIT_CYCLES   = 8000;
  localparam int MORE_TRIES [] = '{0, 1, 3};

  // Time for RESET, TRAINERROR and the PHY's own answers in each try
  localparam realtime OTHER_TIME  = 200us;

  // Time in which no further try may follow
  localparam realtime REST_TIME = 30us;
  localparam realtime LOOK_TIME = CYCLE;

  `uvm_object_utils(ucie_tries_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int die = $urandom_range(NUM_DIES - 1);
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    foreach (MORE_TRIES[i]) try_alone(die, MORE_TRIES[i]);
  endtask

  local task try_alone(int die, int more);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    int              trainings;
    fdi_state_e      ended;
    hold_in_reset();
    cfg.phy_port[die].fit_into(WAIT_CYCLES * CYCLE);
    seq.word   = "ucieRetryTrainingAmt";
    seq.field  = seq.word;
    seq.cycles = more;
    start_on(die, seq);
    start_on(die, ucie_leave_reset_seq::type_id::create("leave"));
    set_training_time(die, WAIT_CYCLES);
    p_sequencer.m_down_checker[die].link_error_ok = 1;
    start_on(die, ucie_start_seq::type_id::create("start"));
    count_trainings(die, more, trainings, ended);
    `uvm_info("training_attempts", $sformatf(
      "%s was given %0d more tries, it trained %0d times, RDI ended in %s",
      ucie_env_cfg::die_name(die), more, trainings, ended.name()), UVM_LOW)
    if (trainings != more + 1)
      `uvm_error("tries_count", $sformatf(
        "expected %0d trainings of %s before RDI left Reset, actual %0d",
        more + 1, ucie_env_cfg::die_name(die), trainings))
    if (ended != FdiStateLinkError)
      `uvm_error("tries_end", $sformatf(
        "expected RDI of %s in LinkError once the last try has failed, actual %s",
        ucie_env_cfg::die_name(die), ended.name()))
    restore_training_time(die);
    p_sequencer.m_down_checker[die].link_error_ok = 0;
    hold_in_reset();
    train_links(1);
    check_rate();
    if (check_link_up("again after a remote that never answered"))
      send_traffic();
  endtask

  // Returns once RDI leaves Reset, or once no pattern has come for the longest
  // time of a try
  local task count_trainings(
    int die, int more, output int trainings, output fdi_state_e ended
  );
    ltsm_state_e last_state = LtsmStateReset;
    realtime     limit      = (more + 1) * (WAIT_CYCLES * CYCLE + OTHER_TIME);
    realtime     start      = $realtime;
    int          count;
    while (rdi_state(die) == FdiStateReset && $realtime - start < limit) begin
      automatic ltsm_state_e state = ltsm_state_e'(cfg.phy_log_vif[die].ltsm_state);
      if (state == LtsmStateSbinit && last_state != LtsmStateSbinit) count++;
      last_state = state;
      #(LOOK_TIME);
    end
    ended = rdi_state(die);
    #(REST_TIME);
    trainings = count;
  endtask
endclass
