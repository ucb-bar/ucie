// The remote requests LinkReset, Disabled or LinkError while the link still
// trains or retrains, once in each state. A die has to follow from Reset and
// from Retrain, directly or through Active, and has to answer. Then the link
// has to train again without side effects.
//
// Dies of the design first complete the training, so the testbench sends
// the request on the wire, and removes the answer that the other die didn't
// request. That die then goes down as well, as a remote would that had sent the
// request.
class ucie_asked_early_vseq extends ucie_link_vseq;
  typedef struct {
    string       name;
    logic [15:0] request;
    logic [15:0] answer;
    fdi_state_e  state;
  } ask_t;

  localparam ask_t ASKS [3] = '{
    '{"linkreset", 16'h0109, 16'h0209, FdiStateLinkReset},
    '{"disabled",  16'h010C, 16'h020C, FdiStateDisabled},
    '{"linkerror", 16'h010A, 16'h020A, FdiStateLinkError}};

  // No request can arrive before the end of SBINIT
  localparam ltsm_state_e TRAINING [] = '{
    LtsmStateParam, LtsmStateCal, LtsmStateRepairClk, LtsmStateRepairVal, LtsmStateReversalMb,
    LtsmStateRepairMb,
    LtsmStateValVref, LtsmStateDataVref, LtsmStateSpeedIdle, LtsmStateTxSelfCal, LtsmStateRxClkCal,
    LtsmStateValTrainCenter, LtsmStateValTrainVref, LtsmStateDataTrainCenter1,
    LtsmStateDataTrainVref,
    LtsmStateRxDeskew, LtsmStateDataTrainCenter2, LtsmStateLinkSpeed, LtsmStateRepair,
    LtsmStateLinkInit};
  localparam ltsm_state_e RETRAINING [] = '{
    LtsmStatePhyRetrain, LtsmStateTxSelfCal, LtsmStateRxClkCal, LtsmStateDataTrainCenter1,
    LtsmStateLinkSpeed};

  // First request of a Physical Layer that has completed its training
  localparam logic [15:0] ASK_ACTIVE = 16'h0101;

  // Source and destination of a message between the two PHYs
  localparam logic [2:0] FROM_PHY = 3'b010;
  localparam logic [2:0] TO_PHY   = 3'b110;

  // One open wire in the upper half, which takes the link through REPAIR
  localparam lanes_t      OPEN_WIRE = 1 << (UCIE_LANES - 1);

  // Cycles of the 800 MHz clock that replace the 8 ms of the spec
  localparam int      WAIT_CYCLES = 32000;
  localparam realtime LONGEST     = 3 * WAIT_CYCLES * CYCLE;
  localparam realtime LOOK_TIME   = 10ns;

  // Time for a state to get from RDI to the PHY's state machine
  localparam realtime     FOLLOW_TIME = 2us;

  // Die must not leave LinkError before the end of this time
  localparam realtime     WATCH_TIME  = 5us;

  // Longer than `link_error_min_cycles`
  localparam realtime ERROR_TIME = 12us;
  localparam int      MAX_IN_NS  = 300;
  localparam int      SOME_WORDS = 64;

  `uvm_object_utils(ucie_asked_early_vseq)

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
    foreach (ASKS[k]) if (runs(ASKS[k].name)) ask_in_all(ASKS[k]);
  endtask

  protected virtual task ask_in_all(ask_t request_method);
    ltsm_state_e states [] = TRAINING;
    states.shuffle();
    foreach (states[i]) ask_in(request_method, states[i], 0);
    states = RETRAINING;
    states.shuffle();
    foreach (states[i]) ask_in(request_method, states[i], 1);
  endtask

  protected task shorten_waits(int die);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    seq.cycles = WAIT_CYCLES;
    start_on(die, seq);
    set_training_time(die, WAIT_CYCLES);
  endtask

  protected task ask_in(ask_t request_method, ltsm_state_e state, bit retrain);
    int    die    = $urandom_range(NUM_DIES - 1);
    int    remote = NUM_DIES - 1 - die;
    string where  = {request_method.state.name(), " on ", ucie_env_cfg::die_name(die),
                     " in ", state.name()};
    if (retrain) where = {where, " of a retrain"};
    if (retrain && !links_up()) return;
    foreach (cfg.log[i]) begin
      p_sequencer.m_down_checker[i].link_error_ok = 1;
      p_sequencer.m_down_checker[i].in_race       = 1;
    end
    if (!retrain) hold_in_reset();

    // Remote whose request for Active is pending may only request LinkError,
    // so the other requests are sent before that one
    if (request_method.state != FdiStateLinkError)
      cfg.link_cfg[remote].link_vif.drop_packets(
        sb_packet::match_message(sb_packet::OP_MSG, ASK_ACTIVE),
        sb_packet::message_bits());
    fork
      if (retrain) retrain_link();
      else train_links(1);
      begin
        if (state == LtsmStateRepair) open_a_wire(die);
        wait_for_state(die, state);
        #($urandom_range(MAX_IN_NS) * 1ns);
        ask_on_wire(request_method, die, where);
        bring_along(request_method, remote);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    foreach (cfg.link_cfg[i]) begin
      cfg.link_cfg[i].link_vif.release_packets();
      cfg.link_cfg[i].link_vif.open_lanes('0);
    end
    start_again(where);
    foreach (cfg.log[i]) begin
      p_sequencer.m_down_checker[i].link_error_ok = 0;
      p_sequencer.m_down_checker[i].in_race       = 0;
    end
  endtask

  // Die has to enter the state and has to answer
  protected task ask_on_wire(ask_t request_method, int die, string where);
    virtual link_if source_link_vif = cfg.link_cfg[NUM_DIES - 1 - die].link_vif;
    virtual link_if return_link_vif = cfg.link_cfg[die].link_vif;
    sb_packet       packet          = sb_packet::type_id::create("packet");
    realtime        start           = $realtime;
    realtime        entered;
    packet.header = sb_packet::vendor_message(request_method.request, '0, TO_PHY);
    packet.header[sb_packet::SOURCE_BIT +: 3] = FROM_PHY;
    packet.fix_parity();
    return_link_vif.drop_packets(sb_packet::match_message(sb_packet::OP_MSG, request_method.answer),
                      sb_packet::message_bits());
    source_link_vif.relay_packets();
    p_sequencer.m_down_checker[NUM_DIES - 1 - die].bench_asks =
      request_method.state != FdiStateLinkError;
    source_link_vif.sb_extra.push_back(packet.raw());
    `uvm_info("asked_early", {"the remote requests ", where}, UVM_LOW)
    fork begin
      fork
        begin
          while (rdi_state(die) != request_method.state) #(CYCLE);
          entered = $realtime;
          while (return_link_vif.sb_dropped == 0) #(LOOK_TIME);
        end
        #(LONGEST);
      join_any
      disable fork;
    end join
    if (entered == 0)
      `uvm_error("asked_early_state", $sformatf(
        "expected RDI in %s after %s, it is in %s", request_method.state.name(), where,
        rdi_state(die).name()))
    if (return_link_vif.sb_dropped == 0)
      `uvm_error("asked_early_answer",
        {"expected an answer to ", where, ", actual none"})
    if (entered > 0 && return_link_vif.sb_dropped > 0)
      `uvm_info("asked_early", $sformatf(
        "%s entered after %0.2f us, the answer was sent after %0.2f us", where,
        (entered - start) / 1us, ($realtime - start) / 1us), UVM_LOW)

    // Remote's own request and its answer follow
    return_link_vif.sb_drop = 0;
    if (request_method.state == FdiStateLinkError) stays_in_error(die, where);
  endtask

  // PHY has to stay in TRAINERROR while RDI is in LinkError
  protected task stays_in_error(int die, string where);
    ltsm_state_e state;
    realtime     start;
    #(FOLLOW_TIME);
    start = $realtime;
    do begin
      state = ltsm_state_e'(cfg.phy_log_vif[die].ltsm_state);
      if (state != LtsmStateTrainError) break;
      #(LOOK_TIME);
    end while ($realtime - start < WATCH_TIME);
    check_rdi(die, FdiStateLinkError);
    if (state != LtsmStateTrainError)
      `uvm_error("asked_early_stays", $sformatf(
        "expected TRAINERROR with RDI in LinkError after %s, it is in %s",
        where, state.name()))
  endtask

  // Remote ends in the same state, or in LinkError if its training failed
  protected task bring_along(ask_t request_method, int remote);
    realtime start = $realtime;
    if (request_method.state != FdiStateLinkError)
      request(remote, request_method.state == FdiStateLinkReset ? LinkDownReset : LinkDownDisabled);
    while (!(rdi_state(remote) inside {request_method.state, FdiStateLinkError}) &&
           $realtime - start < LONGEST) #(LOOK_TIME);
    if (!(rdi_state(remote) inside {request_method.state, FdiStateLinkError}))
      `uvm_error("asked_early_remote", $sformatf(
        "expected the remote in %s or LinkError as well, it is in %s",
        request_method.state.name(), rdi_state(remote).name()))
    #(FOLLOW_TIME);
    request(remote, LinkDownStays);
  endtask

  // Die may still be in LinkError, which it leaves only on a start after its
  // minimum time there
  protected task start_again(string where);
    int first = $urandom_range(NUM_DIES - 1);
    #(ERROR_TIME);
    fork
      serve_die(first, 1);
      begin
        #(FOLLOW_TIME);
        serve_die(NUM_DIES - 1 - first, 1);
      end
    join
    check_rate();
    if (check_link_up({"again after ", where})) send_traffic();
  endtask

  protected task retrain_link();
    int asks = $urandom_range(NUM_DIES - 1);
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
    join
  endtask

  protected task open_a_wire(int die);
    wait_for_state(die, LtsmStateDataTrainVref);
    cfg.link_cfg[die].link_vif.open_lanes(OPEN_WIRE);
  endtask

  protected task wait_for_state(int die, ltsm_state_e state);
    int unsigned earlier = cfg.log[die].visits(state);
    realtime     start   = $realtime;
    while (cfg.log[die].visits(state) == earlier &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    if (cfg.log[die].visits(state) == earlier)
      `uvm_error("asked_early_training", $sformatf(
        "expected the training to get to %s, it is in %s", state.name(),
        cfg.log[die].state().name()))
  endtask
endclass
