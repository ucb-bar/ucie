// Link that is up goes to LinkReset, and die A's Protocol Layer requests
// Disabled soon after that. The start of the request is swept over one round
// trip on RDI, so the request reaches die B before, while and after die B's RDI
// goes down. Die A sends no request once its own RDI is down. No packet is held
// on the wires. Die B requests LinkReset, and die A requests Disabled from its
// answer on, as its FDI may stay in Active until its RDI is down. In the part
// "own" die A requests LinkReset itself, and requests Disabled once its FDI is
// in LinkReset.
//
// In the part "back" die B's Protocol Layer requests Active as soon as its FDI
// is in LinkReset, so die B is changing to Reset when the request arrives. It
// still has to go to Disabled, and from there to Reset.
//
// In the part "gone" die A requests both states, and the request for Disabled
// waits on the wires until die B's Physical Layer has given up the link, so it
// arrives with RDI in LinkReset and without pl_inband_pres. The time from there
// to its first bit is varied.
//
// Request that was sent takes die B to Disabled at any of these steps. If
// none was sent, as die A's link was down first, die B may stay in LinkReset.
//
// Without the Management Transport protocol, reception of a packet with the
// training state machine in RESET isn't guaranteed. If the Physical Layer
// forwards it to the Adapter, die B still has to follow it. If not, die B may
// stay in LinkReset.
class ucie_disable_sweep_vseq extends ucie_link_vseq;
  localparam string   ASK_DISABLE = "LinkMgmt.Adapter0.Req.Disable";
  localparam string   SAY_DISABLE = "LinkMgmt.Adapter0.Rsp.Disable";
  localparam string   SAY_RESET   = "LinkMgmt.Adapter0.Rsp.LinkReset";
  localparam realtime LOOK_TIME   = CYCLE;
  localparam int      WAITS_NS [] = '{
    0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 34, 40, 80, 160,
    240, 400};

  // If die A itself sent the answer, the link stays up for longer after it
  localparam int      BEHIND_ANSWER_NS [] = '{
    0, 40, 80, 160, 220, 240, 250, 256, 260, 262, 264, 266, 268, 270, 272, 274,
    276, 278, 280, 284, 300, 400};

  // With a gated clock die A's RDI goes down earlier
  localparam int      BEHIND_ANSWER_GATED_NS [] = '{
    0, 40, 80, 160, 216, 218, 220, 222, 224, 226, 228, 230, 232, 234, 236, 238,
    240, 242, 244, 250, 300, 400};

  // Time from the end of pl_inband_pres to the request
  localparam int          BEHIND_NS [] = '{0, 20, 50, 100, 200, 500, 1000, 3000};
  localparam logic [15:0] REQ_DISABLE  = 16'h030C;

  // State of die B's RDI from the first to the last bit of the request
  typedef enum int {DisableMomentBefore, DisableMomentWhile, DisableMomentAfter,
      DisableMomentNotSent} disable_moment_e;
  local int unsigned tries [disable_moment_e];
  local bit          goes_back;

  // Number of requests that arrived without pl_inband_pres
  local int unsigned  without_link;

  // Number of those that die B has to follow, whatever state its Physical Layer
  // was in
  local int unsigned  strict;

  // Number of requests that arrived with die B's training in RESET
  local int unsigned in_reset;
  local int unsigned in_reset_handed_on;

  `uvm_object_utils(ucie_disable_sweep_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int waits [];
    int asks = cfg.wants_only("own") || cfg.wants_only("gone") ? 0 : 1;
    goes_back = cfg.wants_only("back");
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (cfg.wants_only("gone")) begin
      foreach (BEHIND_NS[i]) if (links_up()) begin
        go_down(asks, 0, 1, BEHIND_NS[i] * 1ns);
        if (i < BEHIND_NS.size() - 1) restart_link(asks);
      end
      `uvm_info("disable_sweep", $sformatf(
        {"%0d requests arrived without pl_inband_pres, die B had to follow ",
         "%0d of them. %0d arrived with its training in RESET, and its ",
         "Physical Layer handed on %0d of these"}, without_link, strict, in_reset,
        in_reset_handed_on), UVM_LOW)
      if (strict == 0)
        `uvm_error("disable_sweep_case",
          {"expected a request without pl_inband_pres and in front of RESET, ",
           "there was none"})
      return;
    end
    if (asks == 0) waits = WAITS_NS;
    else if (cfg.clock_of(0) == ClkModeGated) waits = BEHIND_ANSWER_GATED_NS;
    else waits = BEHIND_ANSWER_NS;
    foreach (waits[i]) if (links_up()) begin
      // Seed shifts the steps by less than the smallest step
      go_down(asks, waits[i] * 1ns + $urandom_range(1999) * 1ps);
      if (i < waits.size() - 1) restart_link(asks);
    end
    `uvm_info("disable_sweep", $sformatf(
      {"%0d requests arrived before die B's RDI went down, %0d while it did, %0d ",
       "after it, and %0d were never sent"}, tries[DisableMomentBefore], tries[DisableMomentWhile],
      tries[DisableMomentAfter], tries[DisableMomentNotSent]), UVM_LOW)

    // If die A requests LinkReset itself, die B's RDI is still up for long when
    // the next request arrives. If die B requests it, its RDI goes down around
    // the time of the request
    if ((asks == 0 ? tries[DisableMomentBefore] : tries[DisableMomentWhile] +
        tries[DisableMomentAfter]) == 0)
      `uvm_error("disable_sweep_case", $sformatf(
        "expected requests %s die B's RDI went down, there was none",
        asks == 0 ? "before" : "as"))
  endtask

  local task go_down(int asks, realtime wait_for, bit held = 0,
                     realtime behind = 0);
    virtual fdi_if fdi_vif = p_sequencer.m_fdi_monitor[0].fdi_vif;
    realtime       start   = $realtime;
    foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
    if (held) begin
      cfg.link_cfg[0].link_vif.hold_packets(
        sb_packet::match_message(sb_packet::OP_MSG, REQ_DISABLE),
        sb_packet::message_bits());
      cfg.link_cfg[0].link_vif.sb_let_pass = 1;
      p_sequencer.m_down_checker[0].bench_delays = 1;
    end
    fork
      request(asks, LinkDownReset);
      begin
        while (fdi_vif.state_sts !== FdiStateLinkReset &&
               !(asks == 1 && cfg.log[0].sent_since(SAY_RESET, start)) &&
               $realtime - start < DOWN_LIMIT) #(LOOK_TIME);
        #(wait_for);
        ask(0, FdiStateDisabled, '{FdiStateDisabled});
      end
      if (goes_back) begin
        while (p_sequencer.m_fdi_monitor[1].fdi_vif.state_sts !== FdiStateLinkReset &&
               $realtime - start < DOWN_LIMIT) #(LOOK_TIME);
        ask(1, FdiStateActive, '{FdiStateActive});
      end
      if (held) let_go(start, behind);
    join
    #(DOWN_REST);
    judge(asks, start, wait_for);
    ask(0, FdiStateDisabled, '{});
    cfg.link_cfg[0].link_vif.release_packets();
    p_sequencer.m_down_checker[0].bench_delays = 0;
    if (goes_back) ask(1, FdiStateReset, '{});
  endtask

  local task let_go(realtime start, realtime behind);
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[1];
    while (phy_log_vif.left_presence < start && $realtime - start < DOWN_LIMIT)
      #(LOOK_TIME);
    #(behind);
    cfg.link_cfg[0].link_vif.relay_packets();
  endtask

  local function void judge(int asks, realtime start, realtime waited);
    fdi_state_e      fdi    = p_sequencer.m_fdi_monitor[1].status;
    realtime         down   = cfg.phy_log_vif[1].left_active;
    bit              answer = cfg.log[1].sent_since(SAY_DISABLE, start);
    disable_moment_e moment = DisableMomentNotSent;
    realtime         first;
    bit              may_stay;
    if (cfg.log[0].sent_since(ASK_DISABLE, start)) begin
      first  = cfg.log[0].sent_at[ASK_DISABLE];
      moment = first >= down ? DisableMomentAfter :
               first + SB_PACKET_BITS * CYCLE > down ? DisableMomentWhile : DisableMomentBefore;
    end
    tries[moment]++;
    if (moment != DisableMomentNotSent) begin
      realtime last_bit_at = first + SB_PACKET_BITS * CYCLE;
      realtime entered     = cfg.phy_log_vif[1].went_to_reset;
      bit      resets      = entered > start && entered <= last_bit_at;
      bit      handed_on   = cfg.phy_log_vif[1].disable_handed_on > first;
      bit      gone        = last_bit_at > cfg.phy_log_vif[1].left_presence;
      may_stay            = resets && !handed_on;
      without_link       += gone;
      strict             += gone && !resets;
      in_reset           += resets;
      in_reset_handed_on += resets && handed_on;
      `uvm_info("disable_sweep", $sformatf(
        {"last bit %0.1f ns after the end of pl_inband_pres on die B, which ",
         "is %0.1f ns after the end of its RDI, %s RESET, %s to the Adapter"},
        (last_bit_at - cfg.phy_log_vif[1].left_presence) / 1ns,
        (cfg.phy_log_vif[1].left_presence - down) / 1ns,
        resets ? "in" : "in front of", handed_on ? "handed on" : "not given"),
        UVM_LOW)
    end
    `uvm_info("disable_sweep", $sformatf(
      {"%0.2f ns after %s, request %s, first bit %0.1f ns after the ",
       "end of die B's RDI, FDI ends in %s and %s, answer %b"}, waited / 1ns,
      asks == 1 ? "the answer" : "LinkReset", moment.name(),
      moment == DisableMomentNotSent ? 0.0 : (first - down) / 1ns,
      p_sequencer.m_fdi_monitor[0].status.name(), fdi.name(), answer), UVM_LOW)
    check_states(0, FdiStateDisabled);
    if (goes_back) check_passed(start, moment);
    else if ((moment != DisableMomentNotSent && !may_stay) || fdi != FdiStateLinkReset)
      check_states(1, FdiStateDisabled);
    else check_states(1, FdiStateLinkReset);

    // Die whose RDI is down when the request arrives sends nothing afterwards
    if (moment == DisableMomentBefore && !answer)
      `uvm_error("disable_sweep_answer", $sformatf(
        "expected %s to a request that arrived with RDI in ACTIVE, %0.2f ns wait",
        SAY_DISABLE, waited / 1ns))
  endfunction

  local function void check_passed(realtime start, disable_moment_e moment);
    fdi_monitor fdi   = p_sequencer.m_fdi_monitor[1];
    realtime    reset = fdi.seen_at.exists(FdiStateReset) ? fdi.seen_at[FdiStateReset] :
                                                        0;
    realtime    there = fdi.seen_at.exists(FdiStateDisabled) ?
                        fdi.seen_at[FdiStateDisabled] : 0;
    `uvm_info("disable_sweep", $sformatf(
      "die B was in Disabled %b, in Reset %b, and the last of them is %s",
      there > start, reset > start, fdi.status.name()), UVM_LOW)
    if (moment != DisableMomentNotSent && there < start)
      `uvm_error("disable_sweep_passed", $sformatf(
        "expected die B to go through Disabled on the request, FDI is in %s",
        fdi.status.name()))
  endfunction

  local task ask(int die, fdi_state_e wanted, fdi_state_e answers [$]);
    fdi_ask_seq seq = fdi_ask_seq::type_id::create("seq");
    seq.wanted  = wanted;
    seq.answers = answers;
    seq.start(p_sequencer.fdi_sequencer[die]);
  endtask
endclass
