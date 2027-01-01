// One die is requested to go down while no training is in progress, before the
// first one or after an earlier link. RDI has to follow FDI into the requested
// state, and from there the die must not train, however long its remote sends
// its pattern. Only its own request for Active and a start bring it back.
//
// Die also starts just when its remote gives up, where the two can miss
// each other. New starts have to bring the link up then.
//
// Two parts request the link down around the first RDI Active of a training,
// when the RDI of the remote may still be in Reset.
class ucie_early_down_vseq extends ucie_link_vseq;
  localparam realtime LOOK_TIME   = 10ns;

  // Time for a state to get from one interface to the other
  localparam realtime FOLLOW_TIME = 1us;
  localparam realtime HOLD_TIME   = 5us;

  // Cycles of the 800 MHz clock after which a die without a remote gives up, in
  // place of the 8 ms of the spec, and the time limit for this
  localparam int      SHORT_WAIT   = 4000;
  localparam realtime GIVE_UP_TIME = 20us;

  // Longer than `link_error_min_cycles`
  localparam realtime ERROR_TIME = 12us;
  localparam realtime QUIET_TIME = 100us;

  // Maximum time between the starts of the two dies
  localparam int MAX_APART_NS = 2000;
  localparam int MAX_REST_US  = 50;

  // Number of tries of a start at the end of the remote's pattern, the maximum
  // time between the two, and the longest duration of a training without
  // software
  localparam int      TAIL_TRIES = 8;
  localparam int      TAIL_NS    = 500;
  localparam int      TAIL_WAIT  = 16000;
  localparam realtime TAIL_LIMIT = 100us;

  // Time by which software writes the request ahead of the die's first RDI
  // Active. The request then waits for this state in the Adapter.
  localparam realtime ENTRY_LEADS [] = '{0ns, 150ns, 300ns};
  localparam realtime ENTRY_LOOK  = 1ns;
  localparam int      HEADER_BITS = 64;

  // Number of edges of each die's sideband clock so far
  local int unsigned sent [NUM_DIES];

  // Time of RDI Active of each die in this training, and the time from LINKINIT
  // to it
  local realtime rdi_entered     [NUM_DIES];
  local realtime link_init_takes [NUM_DIES];

  `uvm_object_utils(ucie_early_down_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
      count_sideband(0);
      count_sideband(1);
      learn_link_init(0);
      learn_link_init(1);
    join_none
    bring_up_and_check();
    for (int die = 0; die < NUM_DIES; die++) begin
      if (links_up() && runs("early")) stay_down(die, LinkDownReset, 0);
      if (links_up() && runs("early")) stay_down(die, LinkDownDisabled, 0);
      if (links_up() && runs("later")) stay_down(die, LinkDownReset, 1);
      if (links_up() && runs("later")) stay_down(die, LinkDownDisabled, 1);
      if (links_up() && runs("change")) change_to_disabled(die, 0);
      if (links_up() && runs("change")) change_to_disabled(die, 1);
    end
    for (int die = 0; die < NUM_DIES; die++) begin
      if (links_up() && runs("request_stays")) keep_asking(die, LinkDownReset);
      if (links_up() && runs("request_stays")) keep_asking(die, LinkDownDisabled);
    end
    for (int die = 0; die < NUM_DIES; die++)
      if (links_up() && runs("error")) stay_in_error(die);
    if (links_up() && cfg.wants_only("entry_reset"))
      ask_at_entry(LinkDownReset);
    if (links_up() && cfg.wants_only("entry_disabled"))
      ask_at_entry(LinkDownDisabled);
    if (links_up() && runs("start")) start_in_training();
    if (links_up() && runs("tail"))  meet_the_end();
    if (links_up() && (cfg.wants_only("end_reset") ||
                       cfg.wants_only("end_disabled"))) begin
      stay_down_for_good(cfg.wants_only("end_reset") ? LinkDownReset :
                                                       LinkDownDisabled);
      return;
    end
    if (links_up()) send_traffic();
  endtask

  // One die requests the link down as soon as its own RDI is in Active, while
  // the RDI of the other may still be in Reset. Both have to go to the
  // requested state.
  local task ask_at_entry(link_down_e down);
    int unsigned ahead;
    int unsigned tries;
    foreach (ENTRY_LEADS[i])
      for (int die = 0; die < NUM_DIES && links_up(); die++) begin
        bit early;
        ask_once_at_entry(die, down, ENTRY_LEADS[i], early);
        ahead += early;
        tries++;
      end
    `uvm_info("early_down", $sformatf(
      "%0d of %0d requests for %s arrived with the remote's RDI in Reset",
      ahead, tries, rest_state(down).name()), UVM_LOW)
  endtask

  local task ask_once_at_entry(int die, link_down_e down, realtime lead,
                               output bit early);
    int          other   = NUM_DIES - 1 - die;
    string       message = {"LinkMgmt.Adapter0.Req.",
                            down == LinkDownReset ? "LinkReset" : "Disable"};
    int unsigned earlier [NUM_DIES];
    realtime     wrote, start, arrived;
    bit          down_now;
    wait_in_reset();
    foreach (earlier[i]) begin
      earlier[i]     = p_sequencer.m_down_checker[i].count(down);
      rdi_entered[i] = 0;
    end
    start = $realtime;
    fork begin
      fork
        serve_one(0);
        serve_one(1);
        begin
          while (cfg.log[die].state() != LtsmStateLinkInit) #(ENTRY_LOOK);
          #(link_init_takes[die] - lead);
          wrote = $realtime;
          request(die, down);
        end
        begin
          fork
            see_active(0);
            see_active(1);
          join_none
          while (!down_now && $realtime - start < cfg.train_limit) begin
            #(LOOK_TIME);
            down_now = 1;
            foreach (earlier[i])
              if (p_sequencer.m_down_checker[i].count(down) == earlier[i])
                down_now = 0;
          end
          foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
        end
      join
      disable fork;
    end join
    if (cfg.log[die].sent_since(message, start))
      arrived = cfg.log[die].sent_at[message] + HEADER_BITS * CYCLE;
    early = arrived > 0 &&
            (rdi_entered[other] == 0 || arrived < rdi_entered[other]);
    `uvm_info("early_down", $sformatf(
      {"%s requests %s, written %0.1f ns after its RDI Active, it arrived ",
       "%0.1f ns after it and %0.1f ns after the remote's"},
      ucie_env_cfg::die_name(die), rest_state(down).name(),
      (wrote - rdi_entered[die]) / 1ns, (arrived - rdi_entered[die]) / 1ns,
      (arrived - rdi_entered[other]) / 1ns), UVM_LOW)
    if (!down_now)
      `uvm_error("early_entry", $sformatf(
        "expected both dies in %s, they are in %s and %s",
        rest_state(down).name(), rdi_state(0).name(), rdi_state(1).name()))
    foreach (earlier[i]) check_states(i, rest_state(down));
    restart_link(die);
    if (check_link_up("again after a request at RDI Active")) send_traffic();
  endtask

  // Measured in the first training of the run
  local task learn_link_init(int die);
    realtime begins;
    while (cfg.log[die].state() != LtsmStateLinkInit) #(ENTRY_LOOK);
    begins = $realtime;
    see_active(die);
    link_init_takes[die] = rdi_entered[die] - begins;
  endtask

  local task see_active(int die);
    while (rdi_state(die) != FdiStateActive) #(ENTRY_LOOK);
    rdi_entered[die] = $realtime;
  endtask

  // Request for LinkError is held, so the die must not leave this state.
  // Its remote is notified, leaves the state with its own start and then sends
  // its pattern without an answer.
  local task stay_in_error(int die);
    ucie_protocol_seq protocol = ucie_protocol_seq::type_id::create("protocol");
    int               other    = NUM_DIES - 1 - die;
    `uvm_info("early_down", {ucie_env_cfg::die_name(die),
                             " stays in LinkError, requested in ACTIVE"}, UVM_LOW)
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;

    // Either die may have timed out without a remote in an earlier case
    foreach (cfg.log[i]) clear_flags(i);
    protocol.error = 1;
    start_on(die, protocol);
    #(DOWN_REST);
    check_states(die, FdiStateLinkError);
    check_states(other, FdiStateLinkError);
    check_flags(die, ucie_phy_flags_seq::PhyFlagNone);
    check_flags(other, ucie_phy_flags_seq::PhyFlagRemoteError);
    #(ERROR_TIME);
    train_alone(other, die, FdiStateLinkError);
    check_flags(other, ucie_phy_flags_seq::PhyFlagStateTimeout);
    if (ltsm_state_e'(cfg.phy_log_vif[die].ltsm_state) != LtsmStateTrainError)
      `uvm_error("early_leaves_error", $sformatf(
        "expected %s in TRAINERROR as long as RDI is in LinkError",
        ucie_env_cfg::die_name(die)))
    request(die, LinkDownStays);
    #(ERROR_TIME);
    fork
      serve_one(0);
      serve_one(1);
    join
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (check_link_up("again after LinkError")) send_traffic();
  endtask

  // Link isn't requested again, so both dies have to stay silent. One of
  // them has withdrawn its request and the other one still holds it.
  local task stay_down_for_good(link_down_e down);
    int          die = $urandom_range(NUM_DIES - 1);
    int unsigned earlier [NUM_DIES];
    reset_link(die, down);
    #(DOWN_REST);
    check_states(die, rest_state(down));
    if ($urandom_range(1)) request(die, LinkDownStays);

    // The last answers have arrived by now
    #(FOLLOW_TIME);
    earlier = sent;
    #(QUIET_TIME);
    foreach (sent[i])
      if (sent[i] != earlier[i])
        `uvm_error("early_not_quiet", $sformatf(
          "expected no training of %s without a request, it sent %0d clocks",
          ucie_env_cfg::die_name(i), sent[i] - earlier[i]))
    `uvm_info("early_down", $sformatf(
      "the link stayed down in %s for %0.0f us", rest_state(down).name(),
      QUIET_TIME / 1us), UVM_LOW)
  endtask

  local task count_sideband(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    forever @(posedge link_vif.tx_sb_clk) sent[die]++;
  endtask

  local task stay_down(int die, link_down_e down, bit had_link);
    int    other       = NUM_DIES - 1 - die;
    int    first       = $urandom_range(NUM_DIES - 1);
    string description = $sformatf("%s in %s", ucie_env_cfg::die_name(die),
                             rest_state(down).name());
    if (had_link) description = {description, ", requested in ACTIVE"};
    else description = {description, ", requested before any training"};
    `uvm_info("early_down", description, UVM_LOW)
    if (had_link) begin
      reset_link(die, down);
      #(DOWN_REST);
    end else begin
      wait_in_reset();
      request(die, down);
      #(FOLLOW_TIME);
      check_states(other, FdiStateReset);
    end
    check_states(die, rest_state(down));

    // Withdrawing the request requests no other state
    if ($urandom_range(1)) request(die, LinkDownStays);
    train_alone(other, die, rest_state(down));

    // Remote's pattern may have ended long ago when the die is released. A
    // separate part covers the case in which it ends at that time.
    #($urandom_range(MAX_REST_US, 1) * 1us);
    request(die, LinkDownStays);
    fork
      serve_one(first);
      begin
        #($urandom_range(MAX_APART_NS) * 1ns);
        serve_one(NUM_DIES - 1 - first);
      end
    join
    check_rate();
    if (check_link_up({"again after ", description})) send_traffic();
  endtask

  // Software resets both controllers and starts them, but one Protocol Layer
  // still requests LinkReset or Disabled. FDI briefly shows Reset without a
  // request, so the request is a new one and the die has to go down again. It
  // may pass through Active, but no link may result. Its remote is either
  // notified or gives up after its timeout.
  local task keep_asking(int die, link_down_e down);
    int         other = NUM_DIES - 1 - die;
    fdi_state_e rest  = rest_state(down);
    new_request    watcher = new;
    realtime       start;
    ucie_start_seq starts [NUM_DIES];
    `uvm_info("early_down", $sformatf(
      "%s still requests %s after a reset of both",
      ucie_env_cfg::die_name(die), rest.name()), UVM_LOW)
    reset_link(die, down);
    #(DOWN_REST);
    foreach (starts[i]) check_states(i, rest);
    hold_in_reset();
    foreach (starts[i]) begin
      starts[i] = ucie_start_seq::type_id::create(
      $sformatf("starts[%0d]", i));
      set_training_time(i, SHORT_WAIT);
    end
    fork begin
      fork
        watcher.watch(p_sequencer.m_end_checker.fdi_vif[die], rest);
      join_none
      foreach (starts[i])
        start_on(i, ucie_leave_reset_seq::type_id::create("leave"));
      foreach (starts[i]) start_on(i, starts[i]);
      start = $realtime;
      while (!(is_settled(die, rest) && is_settled(other, rest)) &&
             $realtime - start < start_limit(die) + GIVE_UP_TIME) #(LOOK_TIME);
      #(HOLD_TIME);
      disable fork;
    end join
    check_states(die, rest);
    if (!watcher.asked)
      `uvm_error("stays_not_asked", $sformatf(
        "expected FDI of %s to have no request and then to request %s in Reset",
        ucie_env_cfg::die_name(die), rest.name()))
    if (!is_settled(other, rest))
      `uvm_error("remote_state_follows", $sformatf(
        "expected %s in %s or LinkError, FDI is in %s",
        ucie_env_cfg::die_name(other), rest.name(),
        p_sequencer.m_fdi_monitor[other].status.name()))
    request(die, LinkDownStays);
    foreach (starts[i]) restore_training_time(i);
    #(ERROR_TIME);
    fork
      serve_one(0);
      serve_one(1);
    join
    check_rate();
    if (check_link_up("again after a request that stayed")) send_traffic();
  endtask

  local function bit is_settled(int die, fdi_state_e rest);
    return p_sequencer.m_fdi_monitor[die].status inside {rest, FdiStateLinkError};
  endfunction

  // Die that stays in LinkReset still has to follow a request for Disabled.
  // The remote needs no notification, since the link is down already.
  local task change_to_disabled(int die, bit had_link);
    `uvm_info("early_down", $sformatf(
      "%s goes from LinkReset to Disabled, %s", ucie_env_cfg::die_name(die),
      had_link ? "after ACTIVE" : "before any training"), UVM_LOW)
    if (had_link) begin
      reset_link(die, LinkDownReset);
      #(DOWN_REST);
    end else begin
      wait_in_reset();
      request(die, LinkDownReset);
      #(FOLLOW_TIME);
    end
    check_states(die, rest_state(LinkDownReset));
    request(die, LinkDownDisabled);
    #(FOLLOW_TIME);
    check_states(die, rest_state(LinkDownDisabled));
    request(die, LinkDownStays);
    fork
      serve_one(0);
      serve_one(1);
    join
    check_rate();
    if (check_link_up("again after Disabled")) send_traffic();
  endtask

  local task serve_one(int die);
    ucie_trainer_seq trainer = ucie_trainer_seq::type_id::create("trainer");
    trainer.target_rate = cfg.rate;
    trainer.starts      = 1;
    start_on(die, trainer);
  endtask

  local task wait_in_reset();
    hold_in_reset();
    for (int i = 0; i < NUM_DIES; i++)
      start_on(i, ucie_leave_reset_seq::type_id::create("leave"));
    #(FOLLOW_TIME);
    for (int i = 0; i < NUM_DIES; i++) check_states(i, FdiStateReset);
  endtask

  // One die sends its pattern and gives up. The other one has to stay silent
  // throughout.
  local task train_alone(int die, int silent, fdi_state_e rest);
    ucie_link_down_seq over = ucie_link_down_seq::type_id::create("over");
    int unsigned       earlier [NUM_DIES];
    realtime           started;
    set_training_time(die, SHORT_WAIT);
    earlier = sent;
    start_on(die, ucie_start_seq::type_id::create("start"));
    started = $realtime;
    while (sent[die] == earlier[die] && $realtime - started < start_limit(die))
      #(LOOK_TIME);
    if (sent[die] == earlier[die])
      `uvm_error("early_no_pattern", $sformatf(
        "expected the pattern from %s within %0.0f us of its start, actual none",
        ucie_env_cfg::die_name(die), start_limit(die) / 1us))
    `uvm_info("early_down", $sformatf(
      "%s sent its pattern %0.2f us after its start",
      ucie_env_cfg::die_name(die), ($realtime - started) / 1us), UVM_LOW)
    #(HOLD_TIME);
    over.field = "link_training";
    over.limit = GIVE_UP_TIME;
    start_on(die, over);
    if (sent[silent] != earlier[silent])
      `uvm_error("held_die_trains", $sformatf(
        "expected nothing on the sideband of %s in %s, it sent %0d clocks",
        ucie_env_cfg::die_name(silent), rest.name(),
        sent[silent] - earlier[silent]))
    check_states(silent, rest);
    restore_training_time(die);
  endtask

  // Held die starts around the time when its remote gives up. If it detects
  // the last part of the remote's pattern, both wait for each other until they
  // time out, which the spec allows.
  local task meet_the_end();
    int waits;
    for (int i = 0; i < TAIL_TRIES && links_up(); i++) begin
      bit waited;
      start_at_the_end(i, waited);
      waits += waited;
    end
    `uvm_info("early_down", $sformatf(
      "%0d of %0d starts at the remote's end found no remote until the timeout",
      waits, TAIL_TRIES), UVM_LOW)
    if (waits == 0)
      `uvm_error("tail_case", "expected some starts to run into the timeout")
  endtask

  // Tries are spread over the whole range. No software serves the resulting
  // trainings, so each ends by its timeout.
  local task start_at_the_end(int index, output bit waited);
    int die   = $urandom_range(NUM_DIES - 1);
    int other = NUM_DIES - 1 - die;
    int part  = 2 * TAIL_NS / TAIL_TRIES;
    realtime     offset = (index * part + int'($urandom_range(part)) - TAIL_NS)
                          * 1ns;
    int unsigned earlier [NUM_DIES];
    int unsigned trainings;
    reset_link(die, $urandom_range(1) ? LinkDownReset : LinkDownDisabled);
    #(DOWN_REST);
    set_training_time(die, TAIL_WAIT);
    set_training_time(other, SHORT_WAIT);
    foreach (earlier[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    earlier   = sent;
    trainings = cfg.log[die].visits(LtsmStateSbinit);
    start_on(other, ucie_start_seq::type_id::create("start"));
    while (sent[other] == earlier[other]) #(LOOK_TIME);
    #(SHORT_WAIT * CYCLE + offset);
    request(die, LinkDownStays);
    start_on(die, ucie_start_seq::type_id::create("start"));
    wait_rdi(other, FdiStateLinkError);
    set_training_time(other, TAIL_WAIT);
    start_on(other, ucie_start_seq::type_id::create("start"));
    wait_rdi(other, FdiStateReset);

    // Each die stays in LinkError until its next start
    foreach (earlier[i]) wait_rdi(i, FdiStateLinkError);

    // Log enters SBINIT with the first request, which is sent once both
    // dies have detected each other
    waited = cfg.log[die].visits(LtsmStateSbinit) == trainings;
    `uvm_info("early_down", $sformatf(
      "%s started %0.0f ns from its remote's end and %s",
      ucie_env_cfg::die_name(die), offset / 1ns,
      waited ? "found no remote" : "found it later"), UVM_LOW)
    foreach (earlier[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    foreach (earlier[i]) restore_training_time(i);
    fork
      serve_one(0);
      serve_one(1);
    join
    check_rate();
    void'(check_link_up("after new starts"));
  endtask

  // Die without a remote must not stay in a training permanently. It gives up
  // into LinkError, and a new start takes it from there to Reset.
  local task wait_rdi(int die, fdi_state_e state);
    realtime start = $realtime;
    while (rdi_state(die) != state && $realtime - start < TAIL_LIMIT)
      #(LOOK_TIME);
    if (rdi_state(die) != state)
      `uvm_error("rdi_state_reached_in_time", $sformatf(
        "expected the RDI of %s in %s within %0.0f us, it is in %s",
        ucie_env_cfg::die_name(die), state.name(), TAIL_LIMIT / 1us,
        rdi_state(die).name()))
  endtask

  // Spec requires a start to be ignored while the link is in training.
  // LATE_DIE selects the die that receives it, for a fault that acts on only
  // one die.
  local task start_in_training();
    int            die   = $urandom_range(NUM_DIES - 1);
    ltsm_state_e   asked =
      ltsm_state_e'($urandom_range(int'(LtsmStateLinkSpeed), int'(LtsmStateParam)));

    // Start bit of a die that software has started stays set until the
    // training ends. The die that receives the late start is therefore woken up
    // only by the pattern
    bit            starts  [NUM_DIES] = '{default: 1'b1};
    ucie_start_seq start              = ucie_start_seq::type_id::create("start");
    int unsigned   earlier [NUM_DIES];
    void'($value$plusargs("LATE_DIE=%d", die));
    starts[die] = 0;
    foreach (earlier[i]) earlier[i] = cfg.log[i].visits(LtsmStateSbinit);
    `uvm_info("early_down", $sformatf("%s gets a second start in %s",
      ucie_env_cfg::die_name(die), asked.name()), UVM_LOW)
    wait_in_reset();
    fork
      serve_training(starts);
      begin
        while (cfg.log[die].visits(LtsmStateSbinit) == earlier[die] ||
               cfg.log[die].state() < asked) #(LOOK_TIME);
        start_on(die, start);
      end
    join
    if (start.pending)
      `uvm_error("late_start_bit",
        "expected the start bit to read 0, it reads 1")
    foreach (earlier[i])
      if (cfg.log[i].visits(LtsmStateSbinit) != earlier[i] + 1)
        `uvm_error("late_start_trains_once", $sformatf(
          "expected one training of %s, it went through %0d",
          ucie_env_cfg::die_name(i), cfg.log[i].visits(LtsmStateSbinit) - earlier[i]))
    check_rate();
  endtask
endclass
