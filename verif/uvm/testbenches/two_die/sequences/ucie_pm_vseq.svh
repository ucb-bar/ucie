// Remote repeatedly requests power management, which the design doesn't
// support. The die under test has to refuse each time and the link has to
// continue, idle or with traffic, while software of both dies uses the mailbox.
// Each die is the one under test once.
//
// Design's Adapter refuses its Protocol Layer without a message to the
// remote. The testbench therefore puts the remote's requests on the wire, and
// the remote's Protocol Layer sends the same request at the same time.
class ucie_pm_vseq extends ucie_link_vseq;
  localparam int ROUNDS = 12;

  // Mailbox accesses without other sideband traffic, for comparison
  localparam int ALONE  = 20;

  // Retrains that cross a request, each slightly later than the last
  localparam int      CROSSINGS     = 16;
  localparam realtime CROSSING_STEP = 60ns;
  localparam realtime RETRAIN_LIMIT = 200us;

  localparam logic [15:0] L1_REQUEST = 16'h0304;
  localparam logic [15:0] L2_REQUEST = 16'h0308;

  // Adapter of the remote die, as coded in a message
  localparam logic [2:0]  TO_ADAPTER = 3'b101;

  // Every request for the Adapter has the same message code
  localparam logic [63:0] LINK_REQUEST = (64'h03 << 14) | sb_packet::OP_MSG;
  localparam logic [63:0] ITS_CODE     = (64'hff << 14) | 64'h1f;

  // Packet that was already sent has arrived after this time
  localparam realtime PACKET_TIME  = 200ns;
  localparam realtime ANSWER_LIMIT = 20us;

  // From PMNAK to the next request of a remote, and the longest extra pause
  localparam realtime RETRY_TIME  = 2us;
  localparam int      MAX_REST_NS = 3000;
  localparam realtime LOOK_TIME   = 10ns;

  // Remote stays in PMNAK this long before the link leaves ACTIVE
  localparam realtime REST_TIME = 500ns;

  `uvm_object_utils(ucie_pm_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task traffic_both_ways();
    super.traffic_both_ways();
    if (runs("ask")) use_mailboxes_alone();
    if (runs("ask")) foreach (p_sequencer.fdi_sequencer[i]) begin
      ask_for_pm(i, 0);
      ask_for_pm(i, 1);
    end
    super.traffic_both_ways();
  endtask

  task body();
    super.body();
    if (runs("cross")) foreach (p_sequencer.fdi_sequencer[i])
      for (int crossing_index = 0; crossing_index < CROSSINGS && links_up(); crossing_index++)
        cross_retrain(i, crossing_index * CROSSING_STEP);
    if (runs("cross") && links_up()) check_crossings();
    if (runs("leave")) foreach (p_sequencer.fdi_sequencer[i]) begin
      if (links_up()) leave_refused(i, FdiStateRetrain, i);
      if (links_up()) leave_refused(i, FdiStateRetrain, NUM_DIES - 1 - i);
      if (links_up()) leave_refused(i, FdiStateLinkReset, NUM_DIES - 1 - i);
      if (links_up()) leave_refused(i, FdiStateDisabled, NUM_DIES - 1 - i);
    end
    if (links_up()) super.traffic_both_ways();
  endtask

  local function ucie_mailbox_seq new_mailbox(int die, int unsigned accesses);
    ucie_mailbox_seq mailbox = ucie_mailbox_seq::type_id::create("mailbox");
    mailbox.far_regs = p_sequencer.regs[NUM_DIES - 1 - die];
    mailbox.accesses = accesses;
    mailbox.polling  = ucie_mailbox_seq::MailboxPollAlways;
    return mailbox;
  endfunction

  local task use_mailboxes_alone();
    fork
      start_on(0, new_mailbox(0, ALONE));
      start_on(1, new_mailbox(1, ALONE));
    join
    report_waits("no PM requests");
  endtask

  // Mailboxes and the traffic run as long as the remote sends requests
  local task ask_for_pm(int remote, bit traffic);
    ucie_mailbox_seq mailbox     [NUM_DIES];
    int unsigned     refused     [NUM_DIES];
    int unsigned     turned_down [NUM_DIES];
    bit              asking     = 1;
    string           while_what = {ucie_env_cfg::die_name(remote),
                                   " requested PM", traffic ? " under traffic" :
                                   ""};
    foreach (mailbox[i]) begin
      refused[i]     = p_sequencer.m_pm_checker[i].refused;
      turned_down[i] = p_sequencer.m_pm_checker[i].turned_down;
      mailbox[i]     = new_mailbox(i, '1);
    end
    fork
      start_on(0, mailbox[0]);
      start_on(1, mailbox[1]);
      while (traffic && asking) super.traffic_both_ways();
      begin
        fdi_pm_seq seq = fdi_pm_seq::type_id::create("seq");
        seq.rounds = ROUNDS;
        fork
          seq.start(p_sequencer.fdi_sequencer[remote]);
          ask_on_wire(remote, ROUNDS, ANSWER_LIMIT);
        join
        asking = 0;
        foreach (mailbox[i]) mailbox[i].stop = 1;
      end
    join
    report_waits(while_what);
    foreach (refused[i]) begin
      int wanted = i == remote ? ROUNDS : 0;
      check_count(i, "its remote", wanted,
                  p_sequencer.m_pm_checker[i].refused - refused[i]);
      check_count(i, "its Adapter", wanted,
                  p_sequencer.m_pm_checker[i].turned_down - turned_down[i]);
    end
  endtask

  local function void check_count(int die, string requester, int wanted, int actual);
    if (actual != wanted)
      `uvm_error("pm_count", $sformatf(
        "expected %s refused %0d times by %s, it was %0d times",
        ucie_env_cfg::die_name(die), wanted, requester, actual))
  endfunction

  // Remote has no record of the request that the testbench sends in its
  // place, and it may have only one pending. Its own requests therefore wait in
  // the channel meanwhile.
  local task hold_requests(int remote);
    virtual link_if link_vif = cfg.link_cfg[remote].link_vif;
    link_vif.hold_packets(LINK_REQUEST, ITS_CODE);
    link_vif.sb_let_pass = 1;
    #(PACKET_TIME);
  endtask

  // One request at a time, as the remote has to wait for the answer
  local task ask_on_wire(int remote, int rounds, realtime limit);
    virtual link_if link_vif = cfg.link_cfg[remote].link_vif;
    pm_checker      chk      = p_sequencer.m_pm_checker[NUM_DIES - 1 - remote];
    repeat (rounds) begin
      sb_packet    packet  = sb_packet::type_id::create("packet");
      int unsigned earlier = chk.asked;
      realtime     start;
      if (!link_vif.sb_stop) hold_requests(remote);
      while (p_sequencer.m_one_checker[remote].is_open(
               one_request_checker::ADAPTERS)) #(LOOK_TIME);
      start = $realtime;
      packet.header = sb_packet::vendor_message(
        $urandom_range(1) ? L1_REQUEST : L2_REQUEST, '0, TO_ADAPTER);
      packet.fix_parity();
      link_vif.sb_extra.push_back(packet.raw());
      while ((chk.asked == earlier || chk.is_asked()) &&
             $realtime - start < limit) #(LOOK_TIME);
      if (chk.asked == earlier || chk.is_asked()) begin
        `uvm_error("pm_stuck_remote", $sformatf(
          "expected %s to answer the remote's request within %0.0f us",
          ucie_env_cfg::die_name(NUM_DIES - 1 - remote), limit / 1us))
        break;
      end
      link_vif.relay_packets();
      #(RETRY_TIME + $urandom_range(MAX_REST_NS) * 1ns);
    end
    link_vif.release_packets();
  endtask

  // Die under test goes to Retrain with the remote's request in flight
  local task cross_retrain(int remote, realtime moment);
    ucie_retrain_seq redo [NUM_DIES];
    fdi_pm_seq       pm = fdi_pm_seq::type_id::create("pm");
    pm.rounds = 1;
    pm.limit  = RETRAIN_LIMIT;
    foreach (redo[i]) redo[i] = ucie_retrain_seq::type_id::create(
      $sformatf("redo[%0d]", i));
    hold_requests(remote);
    fork
      serve_retrain(remote, redo[remote], 0);
      serve_retrain(NUM_DIES - 1 - remote, redo[NUM_DIES - 1 - remote], 1);
      begin
        #(moment);
        fork
          pm.start(p_sequencer.fdi_sequencer[remote]);
          ask_on_wire(remote, 1, RETRAIN_LIMIT);
        join
      end
    join
    check_rate();
  endtask

  // Both orders have to occur, a request just before Retrain and one during it
  local function void check_crossings();
    foreach (p_sequencer.m_pm_checker[i]) begin
      int across = p_sequencer.m_pm_checker[i].answered_across();
      int later  = p_sequencer.m_pm_checker[i].answered_in_retrain();
      if (across == 0 || later == 0)
        `uvm_error("pm_case", $sformatf(
          {"expected %s to receive requests before and within Retrain, actual %0d ",
           "and %0d times"}, ucie_env_cfg::die_name(i), across, later))
    end
  endfunction

  // Remote holds its request after PMNAK, and one die's software takes the
  // link to Retrain or LinkReset from there
  local task leave_refused(int remote, fdi_state_e way_out, int die);
    ucie_retrain_seq redo [NUM_DIES];
    fdi_pm_exit_seq  pm = fdi_pm_exit_seq::type_id::create("pm");
    pm.way_out = way_out;
    pm.limit   = RETRAIN_LIMIT;
    foreach (redo[i]) redo[i] = ucie_retrain_seq::type_id::create(
      $sformatf("redo[%0d]", i));
    `uvm_info("power_management_refused", $sformatf(
      "%s sends a request, and %s takes the link to %s",
      ucie_env_cfg::die_name(remote), ucie_env_cfg::die_name(die),
      way_out.name()), UVM_LOW)
    fork
      pm.start(p_sequencer.fdi_sequencer[remote]);
      begin
        wait (pm.refused);
        #(REST_TIME);
        if (way_out == FdiStateLinkReset) reset_link(die);
        else if (way_out == FdiStateDisabled) reset_link(die, LinkDownDisabled);
        else
          fork
            serve_retrain(die, redo[die], 1);
            serve_retrain(NUM_DIES - 1 - die, redo[NUM_DIES - 1 - die], 0);
          join
      end
    join
    if (way_out inside {FdiStateLinkReset, FdiStateDisabled}) restart_link(die);
    else check_rate();
    if (links_up()) super.traffic_both_ways();
  endtask

  local function void report_waits(string while_what);
    foreach (p_sequencer.m_reg_checker[i])
      p_sequencer.m_reg_checker[i].report_waits(while_what);
  endfunction
endclass
