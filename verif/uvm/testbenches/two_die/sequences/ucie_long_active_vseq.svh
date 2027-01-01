// Keeps the link in ACTIVE for a long time, with bursts of either die or of
// both, with register accesses across the link, and with idle times between
// them. The timeouts that replace the 8 ms of the spec are short here, and some
// idle times are longer than all of them. A timer that still runs in ACTIVE
// therefore takes the link down within the run. Neither FDI nor RDI may leave
// ACTIVE, no die may retrain or report an error, and the scoreboards tolerate
// no lost word.
class ucie_long_active_vseq extends ucie_link_vseq;
  localparam int      WAIT_CYCLES = 32000;
  localparam realtime LONG_REST   = 1.5 * WAIT_CYCLES * CYCLE;

  // One round in this many has the long idle time, starting with the first
  localparam int      LONG_EVERY  = 6;
  localparam int      SHORT_NS    = 200;
  localparam int      MEDIUM_NS   = 8000;
  localparam int      MOST_WORDS  = 128;

  local bit      is_over;
  local realtime longest_rest;

  `uvm_object_utils(ucie_long_active_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task traffic_both_ways();
    realtime     start = $realtime;
    int unsigned rounds;
    int unsigned retrains [NUM_DIES];
    for (int die = 0; die < NUM_DIES; die++) shorten_waits(die);
    cfg.state_time = WAIT_CYCLES * CYCLE;
    is_over        = 0;
    longest_rest   = 0;
    foreach (retrains[i]) retrains[i] = cfg.log[i].visits(LtsmStatePhyRetrain);
    fork begin
      foreach (cfg.log[i]) begin
        automatic int die = i;
        fork
          check_stays_active(die);
        join_none
      end
      while ($realtime - start < cfg.active_time) begin
        rest(rounds % LONG_EVERY == 0);
        send_round($urandom_range((1 << NUM_DIES) - 1, 1));
        if ($urandom_range(3) == 0) read_across($urandom_range(NUM_DIES - 1));
        rounds++;
      end
      super.traffic_both_ways();
      is_over = 1;
      wait fork;
    end join
    `uvm_info("long_active", $sformatf("%0d rounds of traffic in %0.0f us of ACTIVE",
                                       rounds, ($realtime - start) / 1us), UVM_LOW)
    foreach (cfg.log[i]) begin
      if (cfg.log[i].visits(LtsmStatePhyRetrain) != retrains[i])
        `uvm_error("active_left", $sformatf("expected no retrain of %s, actual %0d",
          ucie_env_cfg::die_name(i), cfg.log[i].visits(LtsmStatePhyRetrain) - retrains[i]))
      check_rests(i, "handshake_timeout_cycles", "handshake_timeout_cycles");
      check_rests(i, "link_error_min_cycles", "adapter_timeout_cycles");
      check_rests(i, "train_edges_left", "train_timeout_cycles");
    end
  endtask

  // Without an idle time longer than the timeout in the register, the time in
  // ACTIVE is no evidence about that timer
  local task check_rests(int die, string word, string field);
    ucie_status_field_seq timeout = ucie_status_field_seq::type_id::create("timeout");
    realtime              limit;
    timeout.word  = word;
    timeout.field = field;
    start_on(die, timeout);
    limit = timeout.value * CYCLE;
    `uvm_info("long_active", $sformatf("longest idle time %0.1f us, %s of %s is %0.1f us",
      longest_rest / 1us, field, ucie_env_cfg::die_name(die), limit / 1us), UVM_LOW)
    if (longest_rest <= limit)
      `uvm_error("rest_too_short", $sformatf("expected an idle time of more than %0.1f us for %s",
                                             limit / 1us, field))
  endtask

  local task shorten_waits(int die);
    ucie_timeout_seq message_time = ucie_timeout_seq::type_id::create("message_time");
    ucie_timeout_seq adapter_time = ucie_timeout_seq::type_id::create("adapter_time");
    message_time.cycles = WAIT_CYCLES;
    start_on(die, message_time);
    adapter_time.use_adapter();
    adapter_time.cycles = WAIT_CYCLES;
    start_on(die, adapter_time);
    set_training_time(die, WAIT_CYCLES);
  endtask

  // Reports immediately, as traffic on a link that left ACTIVE may never end
  local task check_stays_active(int die);
    virtual fdi_if fdi_vif = p_sequencer.m_fdi_monitor[die].fdi_vif;
    string         name    = ucie_env_cfg::die_name(die);
    int unsigned   moves   = fdi_vif.moves;
    int unsigned   errors  = errors_of(die);
    realtime       start   = $realtime;
    while (!is_over && errors_of(die) == errors && fdi_vif.moves == moves &&
           rdi_state(die) == FdiStateActive) #(DOWN_LOOK);
    if (errors_of(die) != errors)
      `uvm_error("active_error", $sformatf(
        "expected no pl_error on %s in ACTIVE, got one after %0.1f us", name,
        ($realtime - start) / 1us))
    else if (!is_over)
      `uvm_error("active_left", $sformatf(
        {"expected %s to stay in ACTIVE, it left after %0.1f us, FDI is in %s ",
         "and RDI in %s"}, name, ($realtime - start) / 1us,
        p_sequencer.m_fdi_monitor[die].status.name(), rdi_state(die).name()))
  endtask

  local function int unsigned errors_of(int die);
    return cfg.phy_log_vif[die].rdi_errors + p_sequencer.m_fdi_monitor[die].fdi_vif.errors;
  endfunction

  local task rest(bit is_long);
    realtime start = $realtime;
    if (is_long) #(LONG_REST);
    else #($urandom_range($urandom_range(1) ? SHORT_NS : MEDIUM_NS) * 1ns);
    if ($realtime - start > longest_rest) longest_rest = $realtime - start;
  endtask

  local task send_round(bit [NUM_DIES-1:0] senders);
    fork begin
      foreach (senders[i]) if (senders[i]) begin
        automatic int die = i;
        fork
          begin
            tl_traffic_seq seq = tl_traffic_seq::type_id::create("seq");
            seq.num_words = $urandom_range(MOST_WORDS, 1);
            seq.start(p_sequencer.request_sequencer[die]);
          end
        join_none
      end
      wait fork;
    end join
  endtask
endclass
