// Remote stops answering when a die takes the link down. The die has to
// wait for the time in its register, not less and at most half as long again. A
// request for LinkReset or Disabled then ends in LinkError, and a request for
// TRAINERROR ends in that state without the answer. The remote then sends a
// request of its own, which would count as an answer, so it is removed as well.
class ucie_no_answer_vseq extends ucie_link_vseq;
  // Cycles of the 800 MHz clock that replace the 8 ms of the spec
  localparam int      WAIT_CYCLES = 16000;
  localparam realtime SHORTEST    = WAIT_CYCLES * CYCLE;
  localparam realtime LONGEST     = 1.5 * SHORTEST;

  // Die may start to count before its request is on the wire, and its state
  // is polled in steps
  localparam realtime CLOSE     = 200ns;
  localparam realtime LOOK_TIME = 5ns;

  // Longer than `link_error_min_cycles`
  localparam realtime ERROR_TIME = 12us;
  localparam int      SOME_WORDS = 64;

  // Request 01h and answer 02h on RDI, and E5h and EAh for TRAINERROR
  localparam logic [15:0] RDI_EITHER    = 16'hFCFF;
  localparam logic [15:0] ENTRY_EITHER  = 16'hF0FF;
  localparam logic [15:0] RDI_LINKRESET = 16'h0009;
  localparam logic [15:0] RDI_DISABLED  = 16'h000C;
  localparam logic [15:0] TRAINERROR    = 16'hE000;
  localparam string       ENTRY_REQ     = "TRAINERROR Entry req";

  `uvm_object_utils(ucie_no_answer_vseq)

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
    num_words = SOME_WORDS;
    for (int i = 0; i < NUM_DIES; i++) shorten_waits(i);
    cfg.state_time = SHORTEST;
    if (runs("linkreset"))  lose_down_answer(die, LinkDownReset);
    if (runs("disabled"))   lose_down_answer(NUM_DIES - 1 - die, LinkDownDisabled);
    if (runs("trainerror")) for (int i = 0; i < NUM_DIES; i++)
      if (links_up()) lose_error_answer(i);
  endtask

  local task shorten_waits(int die);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    seq.cycles = WAIT_CYCLES;
    start_on(die, seq);
  endtask

  local function void lose(int die, logic [15:0] code, logic [15:0] mask);
    cfg.link_cfg[NUM_DIES - 1 - die].link_vif.drop_packets(
      sb_packet::match_message(sb_packet::OP_MSG, code),
      sb_packet::match_message('1, mask));
  endfunction

  // Any other message could also take the die to this state, such as one of a
  // remote that gives up
  local function void lose_all(int die);
    cfg.link_cfg[NUM_DIES - 1 - die].link_vif.drop_packets('0, '0);
  endfunction

  local task lose_down_answer(int die, link_down_e down);
    realtime start = $realtime;
    string   asks  = down == LinkDownReset ? "LinkMgmt.RDI.Req.LinkReset"
                                        : "LinkMgmt.RDI.Req.Disable";
    if (!links_up()) return;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    lose(die, down == LinkDownReset ? RDI_LINKRESET : RDI_DISABLED, RDI_EITHER);
    request(die, down);
    while (!cfg.log[die].sent_since(asks, start) &&
           $realtime - start < DOWN_LIMIT) #(LOOK_TIME);
    lose_all(die);
    while (rdi_state(die) == FdiStateActive &&
           $realtime - start < DOWN_LIMIT + 2 * LONGEST) #(LOOK_TIME);
    check_time(die, asks, start);
    #(DOWN_REST);
    check_states(die, FdiStateLinkError);
    request(die, LinkDownStays);
    come_back(die, asks);
  endtask

  local task lose_error_answer(int die);
    ucie_protocol_seq protocol = ucie_protocol_seq::type_id::create("protocol");
    realtime          start    = $realtime;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    lose(die, TRAINERROR, ENTRY_EITHER);
    protocol.error = 1;
    start_on(die, protocol);
    while (!cfg.log[die].sent_since(ENTRY_REQ, start) &&
           $realtime - start < DOWN_LIMIT) #(LOOK_TIME);
    lose_all(die);
    while (cfg.phy_log_vif[die].ltsm_state !== 5'(LtsmStateTrainError) &&
           $realtime - start < DOWN_LIMIT + 2 * LONGEST) #(LOOK_TIME);
    check_time(die, ENTRY_REQ, start);
    #(DOWN_REST);
    check_states(die, FdiStateLinkError);
    request(die, LinkDownStays);
    come_back(die, ENTRY_REQ);
  endtask

  local function void check_time(int die, string asks, realtime start);
    virtual link_if remote_link_vif = cfg.link_cfg[NUM_DIES - 1 - die].link_vif;
    realtime        waited;
    if (!cfg.log[die].sent_since(asks, start) || remote_link_vif.sb_dropped == 0)
    begin
      `uvm_error("no_answer_case", $sformatf(
        "expected %s and a lost answer to it, actual %0d lost", asks,
        remote_link_vif.sb_dropped))
      return;
    end
    waited = $realtime - cfg.log[die].sent_at[asks];
    `uvm_info("answer_withheld", $sformatf("%s waited %0.3f us after %s",
      ucie_env_cfg::die_name(die), waited / 1us, asks), UVM_LOW)
    if (waited < SHORTEST - CLOSE || waited > LONGEST)
      `uvm_error("no_answer_time", $sformatf(
        "expected %s to wait %0.1f to %0.1f us after %s, actual %0.3f us",
        ucie_env_cfg::die_name(die), SHORTEST / 1us, LONGEST / 1us, asks,
        waited / 1us))
  endfunction

  local task come_back(int die, string asks);
    cfg.link_cfg[NUM_DIES - 1 - die].link_vif.release_packets();
    #(ERROR_TIME);
    train_links(1);
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (check_link_up({"again after a lost answer to ", asks})) send_traffic();
  endtask
endclass
