// Last code of each die in the watched state, and which of the two was sent
// first
class width_code_watch extends uvm_subscriber #(sideband_packet);
  sideband_msg_e request = SidebandMsgMbInitRepairMbApplyDegradeReq;
  bit has_own_code;
  bit has_remote_code;
  lane_map_e own_code;
  lane_map_e remote_code;
  bit is_remote_first;

  `uvm_component_utils(width_code_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void start_over();
    has_own_code = 0;
    has_remote_code = 0;
    is_remote_first = 0;
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern || t.message != request) return;
    if (t.direction == SidebandDirectionToRemote) begin
      has_own_code = 1;
      own_code = lane_map_e'(t.message_info[2:0]);
    end else begin
      has_remote_code = 1;
      remote_code = lane_map_e'(t.message_info[2:0]);
      is_remote_first = !has_own_code;
    end
  endfunction
endclass

// Counts the words that the design sends to the PHY after it has no width left
class lost_width_word_watch extends uvm_subscriber #(mainband_slice);
  width_code_watch codes;
  bit is_watching;
  int unsigned words_sent;
  int unsigned words_quiet;

  `uvm_component_utils(lost_width_word_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(mainband_slice t);
    bit is_word;
    if (!is_watching || !codes.has_own_code || codes.own_code != LaneMapNone)
      return;
    foreach (t.levels[ui])
      is_word |= t.drives.valid && t.levels[ui].valid !== 0 ||
                 (t.drives.data & t.levels[ui].data) !== '0;
    if (!is_word) words_quiet++;
    else if (words_sent++ == 0)
      `uvm_error("no_word_without_width",
                 "expected only quiet words after the design's 000b, actual another")
  endfunction
endclass

// Lanes fail in both halves in the direction to the remote and none in the
// other direction. The remote reports all of its Lanes, so the design sets both
// widths by its own code, which reports that no width is left. The remote
// responds late but sends its request immediately, so its code mostly precedes
// the design's. The training has to end, and no word may be sent after the
// design's code.
//
// In MBTRAIN a die without a width requests a lower rate and not a repair. It
// still enters REPAIR if the remote requests another PHYRETRAIN, which has
// priority over the errors, and then a repair of its own
class own_width_lost_test extends width_test;
  localparam int unsigned ANSWER_NS_LEAST = 100;
  localparam int unsigned ANSWER_NS_MOST = 800;

  // Percentage
  localparam int unsigned ALWAYS = 100;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] MBINIT_CODE = 2;
  localparam logic [3:0] MBTRAIN_CODE = 3;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  typedef enum int {LocalWidthLossInRepairMb, LocalWidthLossInRepair} local_width_loss_state_e;
  local local_width_loss_state_e place;

  local width_code_watch codes;
  local lost_width_word_watch words;
  local bit has_broken_link = 1;

  `uvm_component_utils(own_width_lost_test)

  covergroup lost_widths with function sample(
      local_width_loss_state_e place, bit is_remote_first, bit is_x8);
    option.per_instance = 1;
    option.comment = "MBI-RMB-07, MBTRAIN-30, own code 000b";
    lost_in: coverpoint place;
    first_code: coverpoint is_remote_first;
    module_is_x8: coverpoint is_x8;
    all: cross lost_in, module_is_x8;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    lost_widths = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    codes = width_code_watch::type_id::create("codes", this);
    words = lost_width_word_watch::type_id::create("words", this);
    words.codes = codes;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.packet_port.connect(codes.analysis_export);
    env.phy.transmit_monitor.word_port.connect(words.analysis_export);
  endfunction

  // Four consecutive seeds cover both states with both modules. An x8 module
  // has a separate code for all of its Lanes, unless the remote names them as
  // all
  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
    place = local_width_loss_state_e'($get_initial_random_seed() / 2 % 2);
    cfg.is_x8 = $get_initial_random_seed() % 2;
    cfg.remote.is_x8 = 0;
    cfg.remote.names_x8_as_all = 1;
    cfg.remote.request_delay.set_range(0, 0);
    cfg.remote.answer_delay.set_range(ANSWER_NS_LEAST, ANSWER_NS_MOST);
  endfunction

  // In REPAIR the Lanes fail only after the link was up
  protected virtual function void choose_failing_lanes();
    local_failing_lanes = place == LocalWidthLossInRepairMb ? draw_one_in_each_half() : '0;
    remote_failing = '0;
  endfunction

  // Majority of the Lanes still allows the Lane reversal detection
  local function lane_set_t draw_one_in_each_half();
    int unsigned half = module_lanes() / 2;
    lane_set_t lanes = '0;
    lanes[$urandom_range(half - 1)] = 1;
    lanes[half + $urandom_range(half - 1)] = 1;
    return lanes;
  endfunction

  // Final link has all Lanes again
  protected virtual function void predict_link();
    local_failing_lanes = '0;
    super.predict_link();
  endfunction

  virtual task run_stimulus();
    fork
      if (place == LocalWidthLossInRepairMb) judge_broken_training();
    join_none
    super.run_stimulus();
    if (place == LocalWidthLossInRepair) lose_width_in_retrain();
    if (has_broken_link || env.training_ends.trainings_failed != 1)
      `uvm_error("local_width_loss_ends_training", $sformatf(
          "expected one training to end because no width is left, actual %0d",
          env.training_ends.trainings_failed))
  endtask

  // Link was up at its rate, and LINKSPEED of a Retrain detects the loss
  local task lose_width_in_retrain();
    codes.request = SidebandMsgMbTrainRepairApplyDegradeReq;
    codes.start_over();
    cfg.remote.chained_retrain_percent = ALWAYS;
    env.training_ends.may_fail_trainings = 1;
    fork
      judge_repair();
    join_none
    env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    wait (env.remote.status.state == StateMbTrainLinkSpeed);
    env.to_remote.faults.broken.data = draw_one_in_each_half();
    cfg.remote.repair_percent = ALWAYS;
    wait (env.remote.status.state inside {StatePhyRetrain, StateReset});
    cfg.remote.chained_retrain_percent = 0;
    wait (env.remote.status.state == StateReset);
    cfg.remote.repair_percent = 0;
    bring_up_link();
    predict_link();
    check_link();
    exchange_data();
  endtask

  local task judge_broken_training();
    do @(control_vif.cb); while (control_vif.cb.link_state !== MBINIT_CODE);
    codes.start_over();
    judge_end_from(MBINIT_CODE);
    if (!codes.has_remote_code || codes.remote_code != LaneMapAll)
      `uvm_error("local_width_loss_requested", "expected 011b of the remote")
  endtask

  local task judge_repair();
    while (!codes.has_own_code) @(control_vif.cb);
    judge_end_from(MBTRAIN_CODE);
  endtask

  local task judge_end_from(logic [3:0] first_state);
    bit has_ended;
    words.is_watching = 1;
    while (control_vif.cb.link_state !== RESET_CODE) begin
      if (!(control_vif.cb.link_state inside {first_state, TRAINERROR_CODE})) begin
        `uvm_error("local_width_loss_ends_training", $sformatf(
            "expected TRAINERROR after state %0d, actual state %0d",
            first_state, control_vif.cb.link_state))
        return;
      end
      has_ended |= control_vif.cb.link_state === TRAINERROR_CODE;
      @(control_vif.cb);
    end
    if (!has_ended)
      `uvm_error("local_width_loss_ends_training", $sformatf(
          "expected TRAINERROR after state %0d, actual RESET", first_state))
    has_broken_link = 0;
    words.is_watching = 0;
    `uvm_info("local_width_lost", $sformatf(
        {"%s, the design %s, the remote's %s, the remote's first 0b%0b, ",
         "%0d words quiet"}, place.name(), codes.own_code.name(),
        codes.remote_code.name(), codes.is_remote_first, words.words_quiet),
        UVM_LOW)
    if (words.words_quiet == 0)
      `uvm_error("local_width_loss_requested", "expected words to judge, actual none")
    if (!codes.has_own_code || codes.own_code != LaneMapNone)
      `uvm_error("local_width_loss_requested", "expected 000b of the design")
    lost_widths.sample(place, codes.is_remote_first, is_x8());
    env.to_remote.faults.broken = '0;
    env.to_remote.faults.stuck_low = '0;
    env.to_remote.faults.stuck_high = '0;
    env.training_ends.may_fail_trainings = 0;
  endtask
endclass
