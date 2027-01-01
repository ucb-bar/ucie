// Software reads the start bit to check whether its training is over. The bit
// has to clear itself once the training ends, with a link or an error, and not
// earlier.
//
// In the first part the remote doesn't answer, so the training fails, and the
// next start still has to be accepted. In the second one the remote receives
// the pattern of the die, but its power isn't good, so it must not train. In
// the third one a start comes while the Protocol Layer holds the die in
// LinkError, and has to wait until this ends. In the last one software writes
// no start, so both dies have to stay in RESET and send nothing.
class ucie_start_bit_vseq extends ucie_link_vseq;
  // Timeout of a die without a remote, in cycles of the 800 MHz clock
  localparam int      SHORT_WAIT   = 4000;
  localparam realtime GIVE_UP_TIME = 40us;

  // Time for a state to get from one interface to the other
  localparam realtime FOLLOW_TIME = 1us;
  localparam realtime HOLD_TIME   = 5us;
  localparam realtime LOOK_TIME   = 10ns;

  // Number of edges of each die's sideband clock so far
  local int unsigned sent [NUM_DIES];

  `uvm_object_utils(ucie_start_bit_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
      count_sideband(0);
      count_sideband(1);
    join_none
    bring_up_and_check();
    for (int die = 0; die < NUM_DIES; die++) begin
      if (links_up() && runs("alone")) start_after_failure(die, 0);
      if (links_up() && runs("power")) start_after_failure(die, 1);
      if (links_up() && runs("error")) start_in_link_error(die);
    end
    if (links_up() && runs("unasked")) stay_unasked();
    if (links_up()) send_traffic();
  endtask

  // Only a start, the Adapter or the remote's pattern may begin a training
  local task stay_unasked();
    int unsigned earlier [NUM_DIES];
    realtime     nobody_asks;
    hold_in_reset();
    for (int die = 0; die < NUM_DIES; die++)
      start_on(die, ucie_leave_reset_seq::type_id::create("leave"));
    foreach (earlier[i]) earlier[i] = sent[i];

    // Die that starts to train shows its pattern within this time
    foreach (earlier[i])
      if (start_limit(i) > nobody_asks) nobody_asks = start_limit(i);
    #(FOLLOW_TIME + nobody_asks);

    // Die that is still in its reset sends nothing, whatever it does
    // afterwards
    foreach (earlier[i])
      if (cfg.phy_log_vif[i].reset !== 1'b0 ||
          $realtime - cfg.phy_log_vif[i].left_reset_at < nobody_asks)
        `uvm_error("unasked_case", $sformatf(
          "expected %s out of its reset for %0.0f us, reset is %b for %0.1f us",
          ucie_env_cfg::die_name(i), nobody_asks / 1us, cfg.phy_log_vif[i].reset,
          ($realtime - cfg.phy_log_vif[i].left_reset_at) / 1us))
    foreach (earlier[i])
      if (cfg.phy_log_vif[i].rdi_request === FdiStateActive)
        `uvm_error("unasked_case", {"expected no request for Active on the ",
          "RDI of ", ucie_env_cfg::die_name(i), ", which is a start as well"})
    foreach (earlier[i]) begin
      check_in_reset(i);
      if (sent[i] != earlier[i])
        `uvm_error("no_pattern_without_start", $sformatf(
          "expected no pattern from %s without a start, it sent %0d clocks",
          ucie_env_cfg::die_name(i), sent[i] - earlier[i]))
    end
    come_up(0);
  endtask

  local task count_sideband(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    forever @(posedge link_vif.tx_sb_clk) sent[die]++;
  endtask

  // Remote stays in reset or has no power, so it never trains
  local task start_after_failure(int die, bit no_power);
    int          other = NUM_DIES - 1 - die;
    int unsigned earlier;
    hold_in_reset();
    start_on(die, ucie_leave_reset_seq::type_id::create("leave"));
    if (no_power) begin
      set_power(other, 0);
      start_on(other, ucie_leave_reset_seq::type_id::create("leave"));
      p_sequencer.m_down_checker[other].link_error_ok = 1;
    end
    #(FOLLOW_TIME);
    set_training_time(die, SHORT_WAIT);
    p_sequencer.m_down_checker[die].link_error_ok = 1;
    start_die(die, "a start with no remote");
    wait_rdi(die, FdiStateLinkError);
    expect_cleared(die);
    check_in_reset(other);
    restore_training_time(die);
    earlier = sent[die];
    start_die(die, "a start after a training that failed");
    wait_pattern(die, earlier);
    expect_bit(die, 1, "with the second training under way");
    check_in_reset(other);
    if (no_power) set_power(other, 1);
    come_up(other);
    expect_cleared(die);
    foreach (sent[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask

  local task set_power(int die, bit power_good);
    ucie_power_seq seq = ucie_power_seq::type_id::create("seq");
    seq.good = power_good;
    start_on(die, seq);
  endtask

  local function void check_in_reset(int die);
    ltsm_state_e state = ltsm_state_e'(cfg.phy_log_vif[die].ltsm_state);
    if (state != LtsmStateReset)
      `uvm_error("start_bit_in_reset", $sformatf(
        "expected %s to stay in RESET, it is in %s",
        ucie_env_cfg::die_name(die), state.name()))
  endfunction

  // Both dies are in RESET, and only this one gets a LinkError request
  local task start_in_link_error(int die);
    ucie_protocol_seq protocol = ucie_protocol_seq::type_id::create("protocol");
    int unsigned      earlier  = cfg.log[die].visits(LtsmStateSbinit);
    hold_in_reset();
    for (int i = 0; i < NUM_DIES; i++) begin
      start_on(i, ucie_leave_reset_seq::type_id::create("leave"));
      p_sequencer.m_down_checker[i].link_error_ok = 1;
    end
    #(FOLLOW_TIME);
    protocol.error = 1;
    start_on(die, protocol);
    #(FOLLOW_TIME);
    check_states(die, FdiStateLinkError);
    start_die(die, "a start in LinkError");
    #(HOLD_TIME);
    check_states(die, FdiStateLinkError);
    expect_bit(die, 1, "while LinkError lasts");
    if (cfg.log[die].visits(LtsmStateSbinit) != earlier)
      `uvm_error("start_bit_in_error", {"expected no training of ",
                               ucie_env_cfg::die_name(die), " in LinkError"})
    request(die, LinkDownStays);
    come_up(-1);
    expect_cleared(die);
    for (int i = 0; i < NUM_DIES; i++)
      p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask

  // Only the die given here gets a separate start
  local task come_up(int starter);
    bit starts [NUM_DIES];
    foreach (starts[i]) starts[i] = i == starter;
    serve_training(starts);
    check_rate();
  endtask

  local task start_die(int die, string description);
    ucie_start_seq seq = ucie_start_seq::type_id::create("seq");
    start_on(die, seq);
    if (!seq.pending)
      `uvm_error("start_bit_taken", $sformatf(
        "expected %s to take %s, the bit reads 0", ucie_env_cfg::die_name(die),
        description))
  endtask

  local task expect_bit(int die, bit expected, string when_read);
    ucie_status_field_seq seq = ucie_status_field_seq::type_id::create("seq");
    seq.field = "start_link_training";
    start_on(die, seq);
    if (seq.value != expected)
      `uvm_error("start_bit_value", $sformatf(
        "expected the start bit of %s at %b %s, actual %b",
        ucie_env_cfg::die_name(die), expected, when_read, seq.value))
  endtask

  // Register shows the end of a training slightly later
  local task expect_cleared(int die);
    #(FOLLOW_TIME);
    expect_bit(die, 0, "after the end of its training");
  endtask

  local task wait_rdi(int die, fdi_state_e state);
    realtime start = $realtime;
    while (rdi_state(die) != state && $realtime - start < GIVE_UP_TIME)
      #(LOOK_TIME);
    check_rdi(die, state);
  endtask

  local task wait_pattern(int die, int unsigned earlier);
    realtime start = $realtime;
    while (sent[die] == earlier && $realtime - start < start_limit(die))
      #(LOOK_TIME);
    if (sent[die] == earlier)
      `uvm_error("start_bit_pattern", $sformatf(
        "expected a pattern from %s within %0.0f us of its second start",
        ucie_env_cfg::die_name(die), start_limit(die) / 1us))
  endtask
endclass
