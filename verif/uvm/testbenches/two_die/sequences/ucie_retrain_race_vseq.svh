// Software sends new requests around the time at which a retrain returns the
// link to Active and one die gets there before the other. One die's software
// requests the next retrain. In half of the rounds the other die takes the link
// down as well.
class ucie_retrain_race_vseq extends ucie_link_vseq;
  localparam int      ROUNDS      = 6;

  // Extra rounds in which software waits for the end of the retrain
  localparam int      LATER       = 3;

  // Requests start shortly before the dies request Active and may come
  // until the link is back
  localparam int      MOST_NS   = 700;
  localparam int      EARLY_NS  = 1500;
  localparam realtime LOOK_TIME = 10ns;

  // Link counts as back once it has been active for this long
  localparam realtime QUIET_TIME  = 3us;
  localparam realtime ACCESS_TIME = 300us;
  localparam int      SOME_WORDS  = 64;
  localparam string   BACK        = "LinkMgmt.RDI.Req.Active";

  protected bit          over;
  protected int unsigned serving;

  // Rounds in which the second request still led to a retrain
  local int unsigned second_retrains;

  // Second requests written after software had read the end of the last
  // retrain, and the number of retrains of that die up to then
  local bit          read_end, waits;
  local int unsigned until_asked, second_asks;

  `uvm_object_utils(ucie_retrain_race_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words = SOME_WORDS;
    if (runs("again"))
      for (int round_index = 0; round_index < ROUNDS + LATER && links_up(); round_index++) begin
        waits = round_index >= ROUNDS;
        race(LinkDownStays);
      end
    waits = 0;
    if (runs("down"))
      for (int round_index = 0; round_index < ROUNDS && links_up(); round_index++)
        race(round_index % 2 ? LinkDownDisabled : LinkDownReset);
    `uvm_info("retrain_race", $sformatf(
      {"%0d of the second requests led to another retrain, %0d were written ",
       "after the end of the first"}, second_retrains, second_asks), UVM_LOW)
    if (runs("again") && second_asks < LATER)
      `uvm_error("race_case", $sformatf(
        "expected %0d requests after the end of a retrain, actual %0d", LATER,
        second_asks))
  endtask

  local task race(link_down_e down);
    int          first    = $urandom_range(NUM_DIES - 1);
    int          asks     = $urandom_range(NUM_DIES - 1);
    int          leaves   = NUM_DIES - 1 - asks;
    int unsigned earlier [NUM_DIES];
    int unsigned retrains = cfg.log[asks].visits(LtsmStatePhyRetrain);
    realtime     start    = $realtime;
    foreach (earlier[i]) earlier[i] = p_sequencer.m_down_checker[i].count(down);
    over = 0;
    read_end = 0;
    fork
      serve(0, first == 0);
      serve(1, first == 1);
      if (down == LinkDownStays) use_sideband(0);
      if (down == LinkDownStays) use_sideband(1);
      begin
        fork
          ask_again(asks, start);
          if (down != LinkDownStays) ask_down(leaves, down, start);
        join
        if (down == LinkDownStays) begin
          wait_active();
          check_second(asks);
        end else wait_down(down, earlier);
        end_serving();
      end
    join
    second_retrains += cfg.log[asks].visits(LtsmStatePhyRetrain) > retrains + 1;
    if (down != LinkDownStays) begin
      foreach (earlier[i]) check_states(i, rest_state(down));
      restart_link(leaves);
    end
    if (links_up()) send_traffic();
  endtask

  // Serves every retrain until the round is over
  local task serve(int die, bit asks);
    ucie_retrain_seq redo = ucie_retrain_seq::type_id::create("redo");
    serving++;
    serve_retrain(die, redo, asks);
    while (!over) begin
      #(LOOK_TIME);
      redo = ucie_retrain_seq::type_id::create("redo");
      redo.starts = 0;
      serve_retrain(die, redo, 0);
    end
    serving--;
  endtask

  // Server that has just started loses the record that its link was taken
  // down
  protected task end_serving();
    over = 1;
    while (serving > 0) begin
      foreach (cfg.log[i]) if (!cfg.log[i].link_up) cfg.log[i].taken_down = 1;
      #(LOOK_TIME);
    end
  endtask

  // Reads of the far die keep the queues of the sideband busy meanwhile
  local task use_sideband(int die);
    ucie_mailbox_seq mailbox = ucie_mailbox_seq::type_id::create("mailbox");
    mailbox.far_regs   = p_sequencer.regs[NUM_DIES - 1 - die];
    mailbox.accesses   = 1;
    mailbox.only_reads = 1;
    mailbox.polling    = ucie_mailbox_seq::MailboxPollAlways;
    mailbox.limit      = ACCESS_TIME;
    while (!over && !mailbox.hangs) start_on(die, mailbox);
  endtask

  local task ask_again(int die, realtime start);
    ucie_second_retrain_seq redo;
    redo = ucie_second_retrain_seq::type_id::create("redo");
    redo.waits = waits;
    wait_for_message(die, start);
    #($urandom_range(MOST_NS) * 1ns);
    until_asked = cfg.log[die].visits(LtsmStatePhyRetrain);
    start_on(die, redo);
    read_end = redo.read_end;
  endtask

  // Once software has read that a retrain is over, a new request has to cause
  // one more. An earlier request may be covered by the retrain that is just
  // ending. In both cases the bit clears itself once no retrain is left.
  local task check_second(int die);
    ucie_retrain_bit_seq bit_now;
    bit                  again;
    if (!links_up()) return;
    again   = cfg.log[die].visits(LtsmStatePhyRetrain) > until_asked;
    bit_now = ucie_retrain_bit_seq::type_id::create("bit_now");
    start_on(die, bit_now);
    `uvm_info("retrain_race", $sformatf(
      "second request of %s, Link Training read as %0d before it, %s",
      ucie_env_cfg::die_name(die), !read_end,
      again ? "led to a retrain" : "led to none"), UVM_LOW)
    if (bit_now.asks)
      `uvm_error("retrain_bit_clears_itself", $sformatf(
        "expected Retrain UCIe Link of %s to clear itself with the link back",
        ucie_env_cfg::die_name(die)))
    if (!read_end) return;
    second_asks++;
    if (!again)
      `uvm_error("retrain_second_lost", $sformatf(
        "expected %s to retrain again, its last retrain was over",
        ucie_env_cfg::die_name(die)))
  endtask

  local task ask_down(int die, link_down_e down, realtime start);
    if ($urandom_range(1)) begin
      while (cfg.log[die].state() != LtsmStateLinkSpeed &&
             $realtime - start < cfg.train_limit) #(LOOK_TIME);
      #($urandom_range(EARLY_NS) * 1ns);
    end else begin
      wait_for_message(die, start);
      #($urandom_range(MOST_NS) * 1ns);
    end
    request(die, down);
  endtask

  local task wait_for_message(int die, realtime start);
    while (!cfg.log[die].sent_since(BACK, start) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
  endtask

  local task wait_active();
    realtime start = $realtime;
    realtime since = $realtime;
    while ($realtime - since < QUIET_TIME &&
           $realtime - start < cfg.train_limit) begin
      #(LOOK_TIME);
      for (int i = 0; i < NUM_DIES; i++)
        if (rdi_state(i) != FdiStateActive ||
            p_sequencer.m_fdi_monitor[i].status != FdiStateActive) since = $realtime;
    end
    if ($realtime - since < QUIET_TIME)
      foreach (cfg.log[i]) check_states(i, FdiStateActive);
  endtask

  protected task wait_down(link_down_e down, int unsigned earlier [NUM_DIES]);
    realtime start = $realtime;
    bit      there;
    while (!there && $realtime - start < cfg.train_limit) begin
      #(LOOK_TIME);
      there = 1;
      foreach (earlier[i])
        if (p_sequencer.m_down_checker[i].count(down) == earlier[i]) there = 0;
    end
    check_went_down(there, rest_state(down).name());
    #(DOWN_REST);
  endtask
endclass
