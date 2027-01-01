// Remote reads registers of each die while the link trains, from the end of
// the sideband's start to the last test at the trained rate. Its software needs
// this to inspect a die that is stuck there. The answers must not wait for the
// end of the training, and the training must not be disturbed.
//
// Design's Adapter refuses its software while the link is down, so the
// testbench puts the requests of another remote on the wire. They repeat
// earlier reads through the mailbox, whose answers are known.
class ucie_training_access_vseq extends ucie_mailbox_vseq;
  localparam realtime LOOK_TIME   = 10ns;
  localparam int      MAX_REST_NS = 500;

  // Reads that provide the known answers, of a few registers in both layers
  localparam int      LESSONS     = 12;

  // Remote may have this many requests in progress
  localparam int      TAGS        = 4;
  localparam realtime ANSWER_TIME = 8ms;

  // Completion with data on the sideband
  localparam realtime COMPLETION  = 240ns;

  // Steps between the sideband's start and the first change of the rate
  localparam ltsm_state_e MBINIT [] = '{
    LtsmStateParam, LtsmStateCal, LtsmStateRepairClk, LtsmStateRepairVal, LtsmStateReversalMb,
    LtsmStateRepairMb};

  // Requests that start in LINKSPEED are the last ones. Their limit is the
  // duration of that whole step.
  localparam ltsm_state_e LAST = LtsmStateLinkSpeed;

  // Reads of each die that a remote can repeat
  protected logic [63:0] lessons [NUM_DIES][$];

  // Reads that continue without a pause until RDI of both dies is active
  protected bit until_active;

  // Requests of each die in the current training, by the part they arrived in
  local int unsigned in_mbinit  [NUM_DIES];
  local int unsigned in_mbtrain [NUM_DIES];
  local realtime     slowest;

  `uvm_object_utils(ucie_training_access_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    super.body();
    if (links_up() && runs("reset"))      read_in_first_training();
    if (links_up() && runs("retrain"))    read_in_retrain();
    if (links_up() && runs("link_reset")) read_after(LinkDownReset);
    if (links_up() && runs("disabled"))   read_after(LinkDownDisabled);
  endtask

  // Also run after each training, where the mailbox has to work as before
  protected virtual task use_every_way();
    foreach (lessons[die]) begin
      lessons[die].delete();
      repeat (LESSONS) begin
        ucie_mailbox_seq read = new_mailbox(die, ucie_mailbox_seq::MailboxPollAlways);
        read.accesses   = 1;
        read.only_reads = 1;
        start_on(die, read);
        lessons[die].push_back(p_sequencer.m_reg_checker[die].last_request.header);
      end
    end
  endtask

  local task read_in_first_training();
    hold_in_reset();
    fork
      train_links(1);
      read_all_along(FdiStateReset, 1);
    join
    check_reads("a training from reset", 1);
  endtask

  // When both dies' software starts the link, RDI is still in the state to
  // which the link went down
  local task read_after(link_down_e down);
    int die = $urandom_range(NUM_DIES - 1);
    reset_link(die, down);
    fork
      begin
        #(DOWN_REST);
        foreach (cfg.phy_log_vif[i]) check_rdi(i, rest_state(down));
      end
      restart_link(die);
      read_all_along(FdiStateReset, 1);
    join
    check_reads({"a training out of ", rest_state(down).name()}, 1);
  endtask

  // Retrain has no MBINIT
  local task read_in_retrain();
    int asks = $urandom_range(NUM_DIES - 1);
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
      read_all_along(FdiStateRetrain, 0);
    join
    check_reads("a retrain", 0);
  endtask

  // Completions can delay the messages of the training then
  protected task read_all_along(fdi_state_e rest, bit from_mbinit);
    ltsm_state_e first   = from_mbinit ? LtsmStateParam : LtsmStateTxSelfCal;
    realtime     earlier = cfg.sb_queue_time;
    slowest           = 0;
    cfg.sb_queue_time = earlier + TAGS * COMPLETION;
    fork begin
      for (int i = 0; i < NUM_DIES; i++) begin
        automatic int die = i;
        in_mbinit[die]  = 0;
        in_mbtrain[die] = 0;
        cfg.link_cfg[die].link_vif.relay_packets();
        fork
          read_from(die, first, rest);
        join_none
      end
      wait fork;
    end join
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.release_packets();
    cfg.sb_queue_time = earlier;
  endtask

  // Both dies have to be past the sideband's start, since only then can one
  // answer the other
  local task read_from(int die, ltsm_state_e first, fdi_state_e rest);
    int unsigned earlier [NUM_DIES];
    ltsm_state_e state    = first;
    bit          answered = 1;
    foreach (earlier[i]) earlier[i] = cfg.log[i].visits(first);
    wait_for_visits(first, earlier);
    check_rdi(die, rest);
    while (answered && (until_active ? !both_active() : state != LAST)) begin
      if (!until_active) #($urandom_range(MAX_REST_NS) * 1ns);
      if (!in_training()) return;
      state = cfg.log[die].state();
      if (state inside {MBINIT}) in_mbinit[die]++;
      else in_mbtrain[die]++;
      read_some(die, state, answered);
    end
  endtask

  protected task wait_for_visits(
    ltsm_state_e state, int unsigned earlier [NUM_DIES]
  );
    realtime start = $realtime;
    bit      there;
    while (!there && $realtime - start < cfg.train_limit) begin
      #(LOOK_TIME);
      there = 1;
      foreach (earlier[i])
        if (cfg.log[i].visits(state) == earlier[i]) there = 0;
    end
    if (!there)
      `uvm_error("access_case", {"the link never got to ", state.name()})
  endtask

  // Checker compares the answers. An answer that arrives only once a die's
  // RDI is active is useless for a link that never becomes active.
  local task read_some(int die, ltsm_state_e state, output bit answered);
    reg_access_checker chk   = p_sequencer.m_reg_checker[die];
    int                count = until_active ? TAGS : $urandom_range(TAGS, 1);
    realtime           start = $realtime;
    for (int tag = 0; tag < count; tag++) begin
      sb_packet packet = sb_packet::type_id::create("packet");
      packet.header = lessons[die][$urandom_range(LESSONS - 1)];
      packet.data   = '0;
      packet.header[sb_packet::TAG_BIT +: 5] = 5'(tag);
      packet.fix_parity();
      chk.injected.push_back(packet.header);
      cfg.link_cfg[die].link_vif.sb_extra.push_back(packet.raw());
    end
    while ((chk.injected.size() > 0 || chk.is_busy()) &&
           (until_active || !rdi_active()) &&
           $realtime - start < ANSWER_TIME) #(LOOK_TIME);
    answered = chk.injected.size() == 0 && !chk.is_busy();
    if (!answered)
      `uvm_error("access_answered_before_active", $sformatf(
        {"expected the answers to %0d reads of %s in %s before RDI is active, ",
         "RDI is in %s and %s after %0.2f us"}, count,
        ucie_env_cfg::die_name(die), state.name(), rdi_state(0).name(),
        rdi_state(1).name(), ($realtime - start) / 1us))

    // Lost answer must not count as a missing one later on
    if (!answered) chk.forget_all(0);
    if ($realtime - start > slowest) slowest = $realtime - start;
    `uvm_info("access_in_training", $sformatf(
      "%s sent %0d reads in %s, %s after %0.0f ns in %s",
      ucie_env_cfg::die_name(die), count, state.name(),
      answered ? "all answered" : "no answer", ($realtime - start) / 1ns,
      cfg.log[die].state().name()), UVM_HIGH)
  endtask

  // Part of the training without a read isn't covered
  local task check_reads(string where_seen, bit from_mbinit);
    foreach (in_mbtrain[i]) begin
      if ((from_mbinit && in_mbinit[i] == 0) || in_mbtrain[i] == 0)
        `uvm_error("access_case", $sformatf(
          {"expected reads of %s in every part of %s, actual %0d in MBINIT and ",
           "%0d in MBTRAIN"}, ucie_env_cfg::die_name(i), where_seen,
          in_mbinit[i], in_mbtrain[i]))
      `uvm_info("access_in_training", $sformatf(
        "%s in %s, read %0d times in MBINIT and %0d times in MBTRAIN",
        ucie_env_cfg::die_name(i), where_seen, in_mbinit[i], in_mbtrain[i]),
        UVM_LOW)
    end
    `uvm_info("access_in_training", $sformatf("the slowest answers took %0.0f ns",
                                  slowest / 1ns), UVM_LOW)
    if (check_link_up({"after ", where_seen})) send_traffic();
  endtask

  local function bit in_training();
    ltsm_state_e last_state = until_active ? LtsmStateActive : LtsmStatePhyRetrain;
    foreach (cfg.log[i])
      if (!(cfg.log[i].state() inside {[LtsmStateParam:last_state]})) return 0;
    return 1;
  endfunction

  local function bit both_active();
    foreach (cfg.phy_log_vif[i]) if (rdi_state(i) != FdiStateActive) return 0;
    return 1;
  endfunction

  local function bit rdi_active();
    foreach (cfg.phy_log_vif[i]) if (rdi_state(i) == FdiStateActive) return 1;
    return 0;
  endfunction
endclass
