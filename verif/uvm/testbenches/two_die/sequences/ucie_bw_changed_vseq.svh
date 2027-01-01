// Link loses half of its Lanes or its rate in a retrain, once at the request
// of one die's software and once because of a broken wire. The status bit for a
// change by hardware has to distinguish the two on both dies, whichever die the
// request or the fault came from.
class ucie_bw_changed_vseq extends ucie_lane_repair_vseq;
  localparam string CHANGED = "hw_auton_bw_changed";

  `uvm_object_utils(ucie_bw_changed_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    bit each = cfg.wants_only("each");
    fork
      start_memories();
    join_none
    if ($test$plusargs("NARROW_DIES"))
      foreach (cfg.narrow[i]) begin
        cfg.narrow[i]     = 1;
        cfg.log[i].narrow = 1;
      end
    judge_width_here();
    num_words = SOME_WORDS;
    bring_up_and_check();
    if (!links_up()) return;
    check_bits("the first training", 0);
    for (int die = 0; die < NUM_DIES; die++) begin
      if (runs("asked") || each) ask_for_width(die, 0);
      if (runs("found") || each) lose_width(die);

      // Width can't be reduced twice, so the second change is one of the
      // rate
      if (cfg.rate != Rate4 && runs("asked_found")) ask_for_width(die, 1);

      // Known limit of the design, so it has a separate list entry
      if (cfg.wants_only("taken_back")) take_back(die);
    end
  endtask

  local task ask_for_width(int die, bit fault_follows);
    int            lane            = any_lane();
    string         description     = {"a repair requested on ", ucie_env_cfg::die_name(die)};
    lanes_t        used [NUM_DIES] = '{default: half_without(lane)};
    retrain_code_e says [NUM_DIES] = '{default: RetrainCodeNothing};
    if (!links_up()) return;
    says[die] = RetrainCodeUseRepair;
    clear_bits();
    ask(die, lane, 0);
    retrain(description, says, RetrainCodeUseRepair);
    judge(description, used, cfg.rate, 0);
    if (fault_follows && links_up()) lose_rate(used);
    start_over();
  endtask

  // Software withdraws its request once the retrain has started, and a wire
  // from the other die breaks in the same retrain. The width is therefore
  // selected by the hardware again.
  local task take_back(int die);
    int    lane        = any_lane();
    int    remote_die  = NUM_DIES - 1 - die;
    string description = {"a repair taken back by ", ucie_env_cfg::die_name(die),
                    " and an open wire from ", ucie_env_cfg::die_name(remote_die)};
    lanes_t used [NUM_DIES] = '{default: half_without(lane)};
    if (!links_up()) return;
    clear_bits();
    ask(die, any_lane(), 0);
    fork
      retrain_with_fault(remote_die, lanes_t'(1) << lane, 0);
      withdraw(die);
    join
    judge(description, used, cfg.rate, 1);
    start_over();
  endtask

  // Withdraws the request between the message that selects the path and the
  // state that it selects
  local task withdraw(int die);
    ucie_lane_repair_seq seq     = ucie_lane_repair_seq::type_id::create("seq");
    int unsigned         earlier = cfg.log[die].visits(LtsmStateRepair);
    realtime             start   = $realtime;
    seq.clear = 1;

    // List still contains the entry of an earlier retrain for a short time
    #(LOOK_TIME);
    while (cfg.log[die].retrain_asked.size() == 0 &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    start = $realtime;
    start_on(die, seq);
    `uvm_info("bw_case", $sformatf(
      "%s withdrew it %0.1f ns after its message, %0d visits to REPAIR yet",
      ucie_env_cfg::die_name(die), ($realtime - start) / 1ns,
      cfg.log[die].visits(LtsmStateRepair) - earlier), UVM_LOW)
    if (cfg.log[die].visits(LtsmStateRepair) != earlier)
      `uvm_error("bw_case", "expected the write ahead of REPAIR, it was late")
  endtask

  // Wire breaks after the last step that could repair it, and the check of
  // the speed detects it
  local task lose_width(int die);
    int     lane            = any_lane();
    string  description     = {"an open wire from ", ucie_env_cfg::die_name(die)};
    lanes_t used [NUM_DIES] = '{default: half_without(lane)};
    if (!links_up()) return;
    clear_bits();
    retrain_with_fault(die, lanes_t'(1) << lane, 0);
    judge(description, used, cfg.rate, 1);
    start_over();
  endtask

  // Selects a wire that is still in use, and that works at the lower rate
  local task lose_rate(lanes_t used [NUM_DIES]);
    int    die         = $urandom_range(NUM_DIES - 1);
    int    lane        = any_lane();
    string description = {"a Lane too slow from ", ucie_env_cfg::die_name(die)};
    while (!used[die][lane]) lane = any_lane();
    clear_bits();
    retrain_with_fault(die, lanes_t'(1) << lane, 1);
    judge(description, used, cfg.rate.prev(), 1);
  endtask

  local function int any_lane();
    return $urandom_range((cfg.narrow[0] ? HALF : UCIE_LANES) - 1);
  endfunction

  local task retrain_with_fault(int die, lanes_t broken, bit heals);
    fork begin
      fork
        break_wire(die, broken, heals);
      join_none
      serve_both();
      disable fork;
    end join
    if (cfg.link_cfg[die].link_vif.opened == 0 && !heals)
      `uvm_error("bw_case", "expected a wire to break in the retrain")
  endtask

  // Reads the status when the link is up again, and again after its traffic
  local task judge(
    string description, lanes_t used [NUM_DIES], rate_e rate, bit by_hardware
  );
    if (links_up()) check_bits(description, by_hardware);
    check_link(description, used, rate);
    if (links_up()) check_bits({description, " and some traffic"}, by_hardware);
  endtask

  local task check_bits(string description, bit by_hardware);
    for (int die = 0; die < NUM_DIES; die++) begin
      bit value;
      read_bit(die, value);
      `uvm_info("bandwidth_change", $sformatf("%0d on %s after %s, expected %0d",
        value, ucie_env_cfg::die_name(die), description, by_hardware), UVM_LOW)
      if (value && !by_hardware)
        `uvm_error("bw_changed_told", $sformatf(
          "expected no change by the hardware on %s after %s, it reports one",
          ucie_env_cfg::die_name(die), description))
      if (!value && by_hardware)
        `uvm_error("bw_changed_lost", $sformatf(
          "expected a change by the hardware on %s after %s, it reports none",
          ucie_env_cfg::die_name(die), description))
    end
  endtask

  local task clear_bits();
    for (int die = 0; die < NUM_DIES; die++) begin
      ucie_status_bit_clear_seq seq =
        ucie_status_bit_clear_seq::type_id::create("seq");
      bit value;
      seq.field = CHANGED;
      start_on(die, seq);
      read_bit(die, value);
      if (value)
        `uvm_error("bw_changed_kept", $sformatf(
          "expected the bit at 0 on %s after a write of 1, it reads 1",
          ucie_env_cfg::die_name(die)))
    end
  endtask

  local task read_bit(int die, output bit value);
    ucie_status_field_seq seq =
      ucie_status_field_seq::type_id::create("seq");
    seq.field = CHANGED;
    start_on(die, seq);
    value = seq.value[0];
  endtask

  // New training over intact wires restores the whole width
  protected virtual task start_over();
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.open_lanes('0);
    super.start_over();
  endtask
endclass
