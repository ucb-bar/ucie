// Protocol Layer or the PHY sends requests without a credit. The buffer of
// the Adapter overflows, which is logged and takes the link down. In some
// rounds the Protocol Layer does it right after the PHY, and software clears
// the bit in between
class register_overflow_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 5;

  // For the last ones to arrive
  localparam int unsigned CLOCKS_ASLEEP = 60;
  localparam realtime LOGGING_TIME = 7us;

  // Enough to fill the buffer and the stages behind it that wait for the wake
  localparam int unsigned SHORT_FLOOD = 4 * CONFIG_CREDITS_MAX;

  // Clear occurs in the clocks around a request that finds the buffer of
  // the Protocol Layer full, or a little before the first of these
  localparam int unsigned REQUESTS_BEFORE_LEAST = CONFIG_CREDITS_MAX - 4;
  localparam int unsigned REQUESTS_BEFORE_MOST = CONFIG_CREDITS_MAX + 12;
  localparam int unsigned CLEARS_WITHIN = 8;

  // PHY may enter LinkError late. After that no buffer fills any more, and
  // on the narrowest bus the credits last for 2500 clocks
  localparam int unsigned SLOW_CLOCKS = 4000;

  // Set if the test only needs those rounds
  bit always_changes;

  local config_flood_sequence running;

  `uvm_object_utils(register_overflow_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // After such a clear the bit may be set again or not, so one round runs
  // without the clear. In that round the PHY sends the requests, as the Adapter
  // may answer the Protocol Layer as fast as it sends them
  virtual task body();
    int unsigned plain_round = $urandom_range(ROUNDS - 1);
    expect_reset_with("LinkStatusOverflowLogged");
    for (int unsigned round = 0; round < ROUNDS; round++) begin
      settle();
      if (always_changes || round != plain_round && $urandom_range(1))
        flood_from_both();
      else flood(.from_phy(round == plain_round || $urandom_range(1)));
      #LOGGING_TIME;
      read_log();

      // Credits of lost packets are never returned, so the next link can't
      // come up without a reset
      clock_reset_vif.apply_reset();
    end
    settle();
  endtask

  local task flood(bit from_phy);
    fall_asleep();
    choose_signal();
    send_flood(from_phy);
    wait_clocks(CLOCKS_ASLEEP);
    let_go();
  endtask

  // Log has to name the second buffer after the clear
  local task flood_from_both();
    random_delay transition = p_sequencer.rdi_sequencer.cfg.transition_delay;
    int unsigned shortest = transition.minimum;
    int unsigned longest = transition.maximum;
    fall_asleep();
    transition.set_range(SLOW_CLOCKS, SLOW_CLOCKS);
    mask_all_errors();
    send_flood(1, SHORT_FLOOD);
    fork
      send_flood(0);
      begin
        look();
        wait_for_requests($urandom_range(REQUESTS_BEFORE_MOST,
                                         REQUESTS_BEFORE_LEAST));
        wait_clocks($urandom_range(CLEARS_WITHIN));
        clear_all();
      end
    join

    // Requests that still wait in the Adapter would get answers that fit no
    // request
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusLinkError);
    transition.set_range(shortest, longest);
    wait_clocks(CLOCKS_ASLEEP);
    let_go();
  endtask

  // Wake never falls once it is high, so it can only be withheld after a
  // reset
  local task fall_asleep();
    p_sequencer.rdi_sequencer.cfg.withholds_wake = 1;
    clock_reset_vif.apply_reset();
    p_sequencer.rdi_sequencer.link.wait_for_training();
    fill_mailbox();
  endtask

  // Without the trigger, so the words stay unchanged until the next reset
  local task fill_mailbox();
    word_t low = $urandom();
    word_t high = $urandom();
    access(1, model.mailbox_data_low.get_address(), low);
    access(1, model.mailbox_data_high.get_address(), high);
  endtask

  local task send_flood(
      bit from_phy,
      int unsigned requests = config_flood_sequence::REQUESTS);
    config_flood_sequence flood =
        config_flood_sequence::type_id::create("flood");
    flood.requests = requests;
    flood.model = model;
    running = flood;
    if (from_phy) flood.start(p_sequencer.rdi_sequencer, this);
    else flood.start(p_sequencer.fdi_sequencer, this);
    `uvm_info("flood", $sformatf("%0d requests from the %s", flood.sent,
                                 from_phy ? "PHY" : "Protocol Layer"), UVM_LOW)
  endtask

  local task wait_for_requests(int unsigned count);
    while (running.sent < count) wait_clocks(1);
  endtask

  local task look();
    word_t word;
    access(0, model.uncorrectable_status.get_address(), word);
    access(0, model.header_log_2.get_address(), word);
  endtask

  local task clear_all();
    word_t errors = ALL_ERRORS;
    access(1, model.uncorrectable_status.get_address(), errors);
  endtask

  // LinkError on RDI is an error of its own, so the others stay masked and the
  // pins of FDI only report this one
  local task choose_signal();
    word_t severity = $urandom_range(ALL_ERRORS);
    word_t mask = ALL_ERRORS;
    mask[RECEIVER_OVERFLOW] = $urandom_range(1);
    access(1, model.uncorrectable_severity.get_address(), severity);
    access(1, model.uncorrectable_mask.get_address(), mask);
  endtask

  local task read_log();
    word_t status, kind;
    if ($urandom_range(1)) reset_controller("LinkStatusOverflowLogged");
    access(0, model.uncorrectable_status.get_address(), status);
    access(0, model.header_log_2.get_address(), kind);
    `uvm_info("overflow", $sformatf("status 0x%0h log 0x%0h", status, kind),
              UVM_LOW)
    access(1, model.uncorrectable_status.get_address(), status);
  endtask
endclass
