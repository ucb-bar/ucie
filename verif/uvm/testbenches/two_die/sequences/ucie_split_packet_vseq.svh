// Remote pauses between the header of a sideband packet and its data. The
// spec allows this, as it only limits the shortest gap. The packet therefore
// has to arrive completely after a pause of any length, and no die may report
// an error.
class ucie_split_packet_vseq extends ucie_link_vseq;
  // Pause that a die could treat as the end, and one longer than most
  // timeouts
  localparam int unsigned PAUSES [] = '{700, 100_000};

  // Both have data in the messages of the state itself
  localparam ltsm_state_e STATES []      = '{LtsmStateParam, LtsmStateDataTrainCenter1};
  localparam realtime     LOOK_TIME      = 500ps;
  localparam realtime     TRAINING_LIMIT = 300us;
  localparam realtime     ACCESS_TIME    = 20us;
  localparam int          SOME_WORDS     = 64;

  // Remote's time in RESET is the minimum of the spec, 4 ms. The die itself
  // stays longer, or only as long as in the other tests.
  localparam int unsigned REMOTE_STAY = 3_200_000;
  localparam int unsigned LONG_STAY   = 8_000_000;

  // Time for which the wires of a remote without power stay low, and the time
  // limit for the link of a die that spends both times in RESET
  localparam realtime POWER_OFF     = 5us;
  localparam realtime LONG_TRAINING = 20ms;

  // Die waits for the last answer of the remote without power, 8 ms by
  // default. With a shorter time it is back in RESET when the remote starts.
  localparam int unsigned SHORT_WAIT     = 8000;

  // Target of the write, a word that no other sequence writes
  localparam string       WRITTEN        = "link_status_changed_int_en";

  `uvm_object_utils(ucie_split_packet_vseq)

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
    if (runs("active"))
      foreach (PAUSES[i])
        for (int die = 0; die < NUM_DIES; die++) begin
          split_active(die, PAUSES[i], 0);
          split_active(die, PAUSES[i], 1);
        end

    // Many milliseconds, so this part only runs if selected by name
    if (cfg.wants_only("power"))
      lose_power($urandom_range(NUM_DIES - 1), LONG_STAY);
    if (cfg.wants_only("power_short"))
      lose_power($urandom_range(NUM_DIES - 1), cfg.reset_cycles);
    if (runs("training"))
      foreach (PAUSES[i])
        foreach (STATES[k]) split_training((i + k) % NUM_DIES, PAUSES[i],
                                           STATES[k]);
  endtask

  // Die gets the data of a write by the far die, or of its own read
  local task split_active(int die, int unsigned cycles, bit in_read);
    int              remote_die  = NUM_DIES - 1 - die;
    int              user        = in_read ? die : remote_die;
    virtual link_if  link_vif    = cfg.link_cfg[remote_die].link_vif;
    ucie_mailbox_seq mailbox     = ucie_mailbox_seq::type_id::create("mailbox");
    string           description = $sformatf("%0d clocks inside a %s to %s", cycles,
                                         in_read ? "completion" : "write",
                                         ucie_env_cfg::die_name(die));
    `uvm_info("packet_split", description, UVM_LOW)
    mailbox.far_regs    = p_sequencer.regs[NUM_DIES - 1 - user];
    mailbox.accesses    = 1;
    mailbox.only_reads  = in_read;
    mailbox.only_writes = !in_read;
    mailbox.limit       = ACCESS_TIME + cycles * CYCLE;
    link_vif.split_packets(1, cycles * CYCLE);
    start_on(user, mailbox);
    check_split(link_vif, description);
    end_of(description);
  endtask

  local task split_training(int die, int unsigned cycles, ltsm_state_e state);
    virtual link_if link_vif    = cfg.link_cfg[NUM_DIES - 1 - die].link_vif;
    string          description = $sformatf("%0d clocks inside a packet to %s in %s",
                                      cycles, ucie_env_cfg::die_name(die),
                                      state.name());
    `uvm_info("packet_split", description, UVM_LOW)
    hold_in_reset();
    fork
      train_links(1);
      begin
        int unsigned earlier = cfg.log[die].visits(state);
        realtime     start   = $realtime;
        while (cfg.log[die].visits(state) == earlier &&
               $realtime - start < TRAINING_LIMIT) #(LOOK_TIME);
        link_vif.split_packets(1, cycles * CYCLE);
      end
    join
    check_split(link_vif, description);
    check_rate();
    end_of(description);
  endtask

  // Remote loses its power between the header and the data. It comes back
  // while the die still waits in RESET, or still waits for an answer in the
  // state before. The remote's next bits are a new packet and not the missing
  // data.
  local task lose_power(int die, int unsigned own_stay);
    int              remote_die  = NUM_DIES - 1 - die;
    virtual link_if  link_vif    = cfg.link_cfg[remote_die].link_vif;
    ucie_mailbox_seq mailbox     = ucie_mailbox_seq::type_id::create("mailbox");
    realtime         start       = $realtime;
    string           description = {"a loss of power inside a packet to ",
                                ucie_env_cfg::die_name(die)};
    ucie_status_field_seq earlier   = ucie_status_field_seq::type_id::create("earlier");
    ucie_status_field_seq later     = ucie_status_field_seq::type_id::create("later");
    ucie_timeout_seq      wait_time = ucie_timeout_seq::type_id::create("wait_time");
    `uvm_info("packet_split", description, UVM_LOW)
    run_progress::tell(description);
    cfg.own_reset_cycles[die]        = own_stay;
    cfg.own_reset_cycles[remote_die] = REMOTE_STAY;
    cfg.train_limit                  = LONG_TRAINING;
    for (int i = 0; i < NUM_DIES; i++) begin
      start_on(i, ucie_timing_seq::type_id::create("timing"));
      p_sequencer.m_down_checker[i].link_error_ok = 1;
    end
    mailbox.far_regs    = p_sequencer.regs[die];
    mailbox.accesses    = 1;
    mailbox.only_writes = 1;
    mailbox.may_be_lost = 1;
    mailbox.only_word   = WRITTEN;
    earlier.word        = WRITTEN;
    later.word          = WRITTEN;
    start_on(die, earlier);
    link_vif.split_packets(1, POWER_OFF);
    fork
      start_on(remote_die, mailbox);
      begin
        while (!link_vif.sb_in_split && $realtime - start < ACCESS_TIME)
          #(LOOK_TIME);
        if (!link_vif.sb_in_split)
          `uvm_error("split_case", {"no packet with data arrived for ", description})
        cfg.link_cfg[remote_die].start_cut();
        link_vif.sb_dead = 1;
        run_progress::tell("the remote has no power");
        start_on(remote_die, ucie_hold_reset_seq::type_id::create("hold"));

        // The rest of the packet is lost
        #(2 * POWER_OFF);
        cfg.link_cfg[remote_die].end_cut();
        link_vif.release_packets();
        link_vif.sb_dead = 0;
        run_progress::tell("the remote is back in RESET");
      end
    join

    // Its access was lost with the power
    if (mailbox.hangs || mailbox.ended_as != ucie_mailbox_seq::MailboxStatusUnsupported)
      `uvm_error("split_access", $sformatf(
        "expected the access of %s to end as refused in its reset, %s",
        ucie_env_cfg::die_name(remote_die),
        mailbox.hangs ? "it hangs" : {"got ", mailbox.ended_as.name()}))
    p_sequencer.m_reg_checker[remote_die].forget_all();
    if (own_stay == LONG_STAY) begin
      wait_time.cycles = SHORT_WAIT;
      start_on(die, wait_time);
    end
    take_to_error(die);
    run_progress::tell("the die is in LinkError, both may train from here on");
    if (own_stay == LONG_STAY) begin
      #(2 * SHORT_WAIT * CYCLE);
      wait_time.cycles = wait_time.old_cycles;
      start_on(die, wait_time);
    end
    serve_training('{default: 1'b1});
    check_rate();
    start_on(die, later);
    if (later.value != earlier.value)
      `uvm_error("packet_made_up", $sformatf(
        "expected %s of %s unchanged by a write without its data, 0x%0h became 0x%0h",
        WRITTEN, ucie_env_cfg::die_name(die), earlier.value, later.value))
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (check_link_up({"after ", description})) send_traffic();
    for (int i = 0; i < NUM_DIES; i++)
      check_flags(i, ucie_phy_flags_seq::PhyFlagNone);
  endtask

  // Its own Protocol Layer sends the die through TRAINERROR to RESET
  local task take_to_error(int die);
    ucie_protocol_seq protocol = ucie_protocol_seq::type_id::create("protocol");
    protocol.error = 1;
    start_on(die, protocol);
    #(DOWN_REST);
    check_states(die, FdiStateLinkError);
    request(die, LinkDownStays);
  endtask

  local function void check_split(virtual link_if link_vif, string description);
    if (link_vif.sb_splits != 0)
      `uvm_error("split_case", {"no packet with data arrived for ", description})
    link_vif.release_packets();
  endfunction

  // Neither the log of the PHY nor the error status may show an entry
  local task end_of(string description);
    if (check_link_up({"after ", description})) send_traffic();
    for (int i = 0; i < NUM_DIES; i++) begin
      ucie_error_status_seq errors =
        ucie_error_status_seq::type_id::create("errors");
      start_on(i, errors);
      if (errors.uncorrectable != 0)
        `uvm_error("split_status", $sformatf(
          "expected no error of %s after %s, its status is %b",
          ucie_env_cfg::die_name(i), description, errors.uncorrectable))
      check_flags(i, ucie_phy_flags_seq::PhyFlagNone);
    end
  endtask
endclass
