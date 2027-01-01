// Repair that the design reported in the last Retrain, whether a test of
// the design is in progress, and whether only its last response is missing
class retrain_request_watch extends uvm_subscriber #(sideband_packet);
  retrain_encoding_e local_request;
  bit has_test_open;
  bit waits_for_test_end;

  `uvm_component_utils(retrain_request_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    if (t.direction == SidebandDirectionToRemote &&
        t.message == SidebandMsgPhyRetrainRetrainStartReq)
      local_request = retrain_encoding_e'(t.message_info[2:0]);
    if (t.direction == SidebandDirectionToRemote &&
        t.message == SidebandMsgStartTxInitDToCPointTestReq) has_test_open = 1;
    if (t.direction == SidebandDirectionToRemote &&
        t.message == SidebandMsgEndTxInitDToCPointTestReq) waits_for_test_end = 1;
    if (t.is_clock_pattern ||
        t.direction == SidebandDirectionFromRemote &&
        t.message == SidebandMsgEndTxInitDToCPointTestResp) begin
      has_test_open = 0;
      waits_for_test_end = 0;
    end
  endfunction
endclass

// Software of the local die marks one of its transmit Lanes as faulty, which
// takes effect at the next Retrain. The link disables the half with that Lane,
// or reduces the rate if no half is left. An unused Lane has no effect
class software_repair_test extends retrain_test;
  localparam int unsigned ROUNDS = 4;
  localparam int unsigned X8_PERCENT = 25;
  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] PHYRETRAIN_CODE = 6;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // In the last test a die whose own Lanes are all good uses the width of the
  // other die
  localparam bit FOLLOWS_IN_THE_END = 1;

  protected retrain_request_watch requests;

  // Retrain that Busy represents is in progress
  local bit has_begun;

  `uvm_component_utils(software_repair_test)

  covergroup repairs with function sample(retrain_encoding_e wanted,
                                          bit is_x8, bit is_upper_half);
    option.per_instance = 1;
    option.comment = "PHYRETRAIN-05, Runtime Link Test Control names a Lane";
    need: coverpoint wanted;
    width: coverpoint is_x8;
    half: coverpoint is_upper_half;
    need_and_width: cross need, width;
    need_and_half: cross need, half;
  endgroup

  covergroup halves with function sample(lane_map_e remote, lane_map_e local_side);
    option.per_instance = 1;
    option.comment = "PHYRETRAIN-05, both dies leave out Lanes in one Retrain";
    to_design: coverpoint remote {
      bins maps[] = {LaneMapLowerHalf, LaneMapUpperHalf};
    }
    from_design: coverpoint local_side {
      bins maps[] = {LaneMapLowerHalf, LaneMapUpperHalf};
    }
    both: cross to_design, from_design;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    repairs = new();
    halves = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.is_x8 = happens(X8_PERCENT);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    requests = retrain_request_watch::type_id::create("requests", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.packet_port.connect(requests.analysis_export);
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    fork
      begin
        fork
          clear_busy();
        join_none
        start_training();
        bring_up_link();
        predict_link();
        check_link();
        repeat (ROUNDS) repair_one();
        disable fork;
      end
    join
  endtask

  // Registers of the chip aren't part of this design, so this class models
  // their Busy bit. Busy is cleared once LINKSPEED reports completion or its
  // Retrain ends in ACTIVE, RESET or TRAINERROR, and by no other event. A Start
  // after a Retrain has left PHYRETRAIN applies to the next one, regardless of
  // how this one ends
  protected task clear_busy();
    string fault = injected_fault::name();
    bit has_struck;
    forever begin
      bit is_over;
      @(control_vif.cb);
      if (control_vif.cb.link_state === PHYRETRAIN_CODE &&
          control_vif.is_runtime_test_busy) has_begun = 1;
      is_over = has_begun &&
                control_vif.cb.link_state inside {ACTIVE_CODE, RESET_CODE,
                                              TRAINERROR_CODE};

      // The two injected faults of these registers
      if (fault == "busy_kept_after_failure" && is_over &&
              control_vif.cb.link_state !== ACTIVE_CODE ||
          fault == "busy_dropped_early" && !is_over &&
              control_vif.is_runtime_test_busy &&
              control_vif.cb.has_timed_out === 1) begin
        is_over = !is_over;
        if (!has_struck)
          `uvm_info("fault_injected", {fault, " struck"}, UVM_LOW)
        has_struck = 1;
      end
      if (is_over) has_begun = 0;
      if (control_vif.cb.ends_runtime_test === 1 || is_over)
        control_vif.cb.is_runtime_test_busy <= 0;
    end
  endtask

  // Called when software writes Start
  protected function void start_busy();
    control_vif.cb.is_runtime_test_busy <= 1;
    has_begun = 0;
  endfunction

  local task repair_one();
    int unsigned lane;
    do lane = $urandom_range(is_x8() ? HALF_LANES - 1 : DATA_LANES - 1);
    while (!has_way_out(lane));
    @(control_vif.cb);
    request_repair(lane);
    retrain_for(lane);
  endtask

  protected function void request_repair(int unsigned lane);
    control_vif.cb.repair_lane <= lane;
    control_vif.cb.requests_repair <= 1;
    start_busy();
  endfunction

  protected task retrain_for(int unsigned lane, bit remote_may_join = 1);
    retrain_encoding_e wanted = need_for(lane);
    int unsigned usual_percent = cfg.remote.repair_percent;
    lane_map_e remote_map;
    bit names_both;
    repairs.sample(wanted, is_x8(), lane >= (is_x8() ? HALF_LANES / 2 :
                                                       HALF_LANES));
    `uvm_info("software_repair", $sformatf("Lane %0d of %s, needs %s", lane,
        expected_width.receive.name(), wanted.name()), UVM_LOW)

    // Software of the remote may also mark one of its Lanes for the same
    // Retrain
    names_both = remote_may_join && wanted == RetrainEncodingRepair &&
                 expected_width.transmit == full_map() && $urandom_range(1);
    if (names_both) cfg.remote.repair_percent = PERCENT;
    fork
      retrain();
      begin
        wait (env.remote.status.state == StateMbTrainRepair || !names_both);
        remote_map = names_both ? env.remote.status.working_map :
                                  expected_width.transmit;
        cfg.remote.repair_percent = usual_percent;
      end
    join
    if (names_both) begin
      halves.sample(remote_map, without(lane));
      `uvm_info("repair_requested_by_both_sides", $sformatf("to the design %s, from it %s",
          remote_map.name(), without(lane).name()), UVM_LOW)
    end
    if (requests.local_request != wanted)
      `uvm_error("repair_as_requested", $sformatf(
          "expected %s for Lane %0d, actual %s", wanted.name(), lane,
          requests.local_request.name()))
    if (control_vif.is_runtime_test_busy !== 0)
      `uvm_error("repair_completed", "expected Busy cleared, actual 1")
    if (wanted == RetrainEncodingRepair)
      expected_width = settle_width(remote_map, without(lane),
                                    full_map(), FOLLOWS_IN_THE_END);
    if (wanted == RetrainEncodingSpeedIdle)
      expected_rate = data_rate_e'(expected_rate - 1);
    check_link();
    exchange_data();
  endtask

  // Remote's receive Lanes are the design's transmit Lanes
  protected function retrain_encoding_e need_for(int unsigned lane);
    lane_set_t in_use = lanes_of(expected_width.receive);
    if (!in_use[lane]) return RetrainEncodingTxSelfCal;
    return without(lane) == LaneMapNone ? RetrainEncodingSpeedIdle : RetrainEncodingRepair;
  endfunction

  // At the lowest rate a link without a narrower width has to go down
  protected function bit has_way_out(int unsigned lane);
    return need_for(lane) != RetrainEncodingSpeedIdle || expected_rate != DataRate4Gt;
  endfunction

  protected function lane_map_e without(int unsigned lane);
    lane_set_t working = lanes_of(expected_width.receive);
    working[lane] = 0;
    return map_of_working_lanes(working, expected_width.receive, is_x8());
  endfunction
endclass
