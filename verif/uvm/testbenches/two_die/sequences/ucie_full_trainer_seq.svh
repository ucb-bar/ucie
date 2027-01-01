// Trains every step of MBTRAIN that has a register to adjust. A step whose
// sweep finds no edge leaves its setting unchanged and reports this.
class ucie_full_trainer_seq extends ucie_trainer_seq;
  // Range of reference codes. The level of the first one is above the swing of
  // a terminated Lane and that of the last one below it.
  localparam int VREF_LOW  = 120;
  localparam int VREF_HIGH = 248;

  // Delay of a Lane's sampling clock, in taps
  localparam int RX_TAPS = 32;

  // Phases of the sender that a test can request, besides its center
  localparam clock_phase_e EDGE_PHASES [2] = '{ClockPhaseLeft, ClockPhaseRight};
  localparam string        EDGE_NAMES  [2] = '{"left", "right"};

  protected int unsigned vref     [RESULT_LANES];
  protected int unsigned rx_delay [RESULT_LANES];

  `uvm_object_utils(ucie_full_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task configure();
    super.configure();
    foreach (vref[lane]) vref[lane] = cfg.vref_code;
  endtask

  virtual task train(ltsm_state_e state);
    case (state)
      LtsmStateValVref:          center_vref(state, VALID_LANE, VALID_LANE);
      LtsmStateDataVref:         center_vref(state, 0, UCIE_LANES - 1);
      LtsmStateValTrainCenter:   center_clock(state, VALID_ONLY);
      LtsmStateValTrainVref:     center_vref(state, VALID_LANE, VALID_LANE);
      LtsmStateDataTrainCenter1: begin
        center_clock(state, data_and_valid());
        note_lane_spread();
      end
      LtsmStateDataTrainVref:    begin
        center_vref(state, 0, UCIE_LANES - 1);
        check_partner_edges(state);
      end
      LtsmStateRxDeskew:         deskew(state);
      LtsmStateDataTrainCenter2: recenter_clock(state);
      default:             ;
    endcase
  endtask

  // Moves the reference of a group of Lanes together and sets each Lane to the
  // middle of its own passing range
  local task center_vref(ltsm_state_e state, int first, int last_vref);
    lane_sweep           sweep    = lane_sweep::type_id::create("sweep");
    test_result_t        result;
    lane_sweep::window_t window;
    int                  lowest   = VREF_HIGH, highest = VREF_LOW;
    int                  below    = VREF_HIGH, above = VREF_HIGH;
    bit                  low_seen = 1, high_seen = 1;
    for (int code = VREF_LOW; code <= VREF_HIGH; code += cfg.vref_step) begin
      for (int lane = first; lane <= last_vref; lane++) write_vref(lane, code);
      point_test(state, ClockPhaseCenter, result);
      show_point(state, "reference", code, result);
      sweep.add(code, result.lanes);
    end
    for (int lane = first; lane <= last_vref; lane++) begin
      if (!is_used(lane)) continue;
      window = sweep.widest(1 << lane);
      if (!log.taken_down && !window.found)
        `uvm_error("no_eye", $sformatf(
          "%s found no passing reference for Lane %0d", state.name(), lane))
      else if (window.low_known && window.high_known)
        vref[lane] = (window.low + window.high) / 2;
      write_vref(lane, vref[lane]);
      if (!window.found) continue;
      low_seen  &= window.low_known;
      high_seen &= window.high_known;
      if (vref[lane] < lowest) lowest = vref[lane];
      if (vref[lane] > highest) highest = vref[lane];
      below = min(below, vref[lane] - window.low);
      above = min(above, window.high - vref[lane]);
    end
    log.note($sformatf("reference %0d to %0d every %0d %s", VREF_LOW,
               VREF_HIGH, cfg.vref_step, sweep.map(lanes_from(first, last_vref))),
             lowest == highest ? $sformatf("%0d", lowest) :
             $sformatf("%0d to %0d", lowest, highest), below, above, low_seen,
             high_seen);
    if (!cfg.phy_has_reference())
      log.remark("this PHY model ignores the reference");
  endtask

  // Logs the distance between the centers of the Lanes' eyes. The sender could
  // delay its Lanes one by one, but only with its clock stopped, so the
  // receivers do it later.
  local function void note_lane_spread();
    int                  first = 2 * line.length(), last_vref = 0;
    lane_sweep::window_t eye;
    if (!eye_known) return;
    for (int lane = 0; lane <= VALID_LANE; lane++) begin
      eye = sweep.around(1 << lane, position);
      if (!eye.found) continue;
      first = min(first, (eye.low + eye.high) / 2);
      if ((eye.low + eye.high) / 2 > last_vref) last_vref = (eye.low + eye.high) / 2;
    end
    log.remark($sformatf("Lanes centered separately at %0d to %0d taps", first,
                         last_vref));
  endfunction

  // Delays the Lanes with remaining time after the clock edge until all of them
  // have as little as the worst one. The remote then centers its clock.
  local task deskew(ltsm_state_e state);
    int right [RESULT_LANES];
    bit seen  = 1;
    int worst = RX_TAPS, best = 0, most = 0;
    string data_map, valid_map;
    sweep_delay(state, 0, UCIE_LANES - 1, right, seen, data_map);
    sweep_delay(state, VALID_LANE, VALID_LANE, right, seen, valid_map);
    for (int lane = 0; lane <= VALID_LANE; lane++) if (is_used(lane)) begin
      worst = min(worst, right[lane]);
      if (right[lane] > best) best = right[lane];
    end
    for (int lane = 0; lane <= VALID_LANE; lane++) if (is_used(lane)) begin
      rx_delay[lane] = right[lane] - worst;
      if (rx_delay[lane] > most) most = rx_delay[lane];
      write_delay(lane, rx_delay[lane]);
    end
    log.note($sformatf(
      "delay 0 to %0d every %0d, data %s, Valid %s, last pass at %0d to %0d",
      RX_TAPS, cfg.rx_delay_step, data_map, valid_map, worst, best),
      $sformatf("up to %0d taps", most), -1, worst, 0, seen);
  endtask

  // Words are aligned to Valid, so Valid stays fixed while the data Lanes move.
  // If Valid alone moves past its own edge, every data Lane fails with it.
  local task automatic sweep_delay(
    ltsm_state_e state, int first, int last_vref, ref int right [RESULT_LANES],
    ref bit seen, output string map_text
  );
    lane_sweep           points = lane_sweep::type_id::create("points");
    lane_sweep::window_t window;
    lane_sweep::lanes_t  group;
    test_result_t        result;
    for (int taps = 0; taps <= RX_TAPS; taps += cfg.rx_delay_step) begin
      for (int lane = first; lane <= last_vref; lane++) write_delay(lane, taps);
      point_test(state, ClockPhaseCenter, result);
      show_point(state, "Lane delay", taps, result);
      points.add(taps, result.lanes);
    end
    for (int lane = first; lane <= last_vref; lane++) if (is_used(lane)) begin
      group       = lane == VALID_LANE ? data_and_valid() : 1 << lane;
      window      = points.around(group, 0);
      right[lane] = window.found ? window.high : 0;
      seen       &= window.high_known;
      write_delay(lane, 0);
    end
    map_text = points.map(first == VALID_LANE ? data_and_valid() :
                                           lanes_from(first, last_vref));
  endtask

  // Searches from the present phase outward in both directions. The eye is
  // already known, so this takes less time than another full sweep.
  local task recenter_clock(ltsm_state_e state);
    int center = position;
    int left_edge, right;
    bit pass = 0;
    bit left_seen, right_seen;

    // Deskew moves the eye by the skew that the test had added, so only a
    // whole sweep finds both of its edges
    if (cfg.lane_skew_taps == 0)
      test_phase(state, center, data_and_valid(), pass);
    if (!pass) begin
      center_clock(state, data_and_valid());
      return;
    end
    walk(state, center, -cfg.phase_step_taps, left_edge, left_seen);
    walk(state, center, cfg.phase_step_taps, right, right_seen);
    if (log.taken_down) return;
    set_eye(left_edge, right, left_seen);
    log.note($sformatf("phase %0d to %0d passing", left_edge, right),
             $sformatf("%0d taps, was %0d", position, center),
             position - left_edge, right - position, left_seen, right_seen);
  endtask

  local task walk(
    ltsm_state_e state, int from, int step, output int passing_vref, output bit seen
  );
    bit pass = 1;
    passing_vref = from;
    while (pass && line.holds(passing_vref + step)) begin
      test_phase(state, passing_vref + step, data_and_valid(), pass);
      if (pass) passing_vref += step;
    end
    seen = !pass;
    if (seen) find_edge(state, data_and_valid(), passing_vref, passing_vref + step);
  endtask

  // Remote moves its clock to the edges it found and the local receiver
  // tests there
  local task check_partner_edges(ltsm_state_e state);
    test_result_t result;
    foreach (EDGE_PHASES[i]) begin
      point_test(state, EDGE_PHASES[i], result);
      show_point(state, EDGE_PHASES[i].name(), i, result);
      log.remark($sformatf("at the remote's %s edge %s", EDGE_NAMES[i],
        (result.lanes & data_and_valid()) == data_and_valid() ? "all pass" :
        $sformatf("only Lanes %h pass", result.lanes)));
    end
  endtask

  local task write_vref(int lane, int code);
    write_phytest($sformatf("rxctl_%0d_vref", lane), code,
      "rxctl vref, the only control of the receiver reference");
  endtask

  local task write_delay(int lane, int taps);
    write_phytest($sformatf("rxctl_%0d_dctrl", lane), (64'd1 << taps) - 1,
      "rxctl dctrl, the only delay of a Lane's sampling clock");
  endtask

  local function lane_sweep::lanes_t lanes_from(int first, int last_vref);
    return (((1 << (last_vref - first + 1)) - 1) << first) &
           (VALID_ONLY | log.rx_lanes());
  endfunction

  // Returns whether the receiver uses a Lane
  local function bit is_used(int lane);
    lanes_t lanes = log.rx_lanes();
    return lane == VALID_LANE || lanes[lane];
  endfunction

  local static function int min(int first_time, int second_time);
    return first_time < second_time ? first_time : second_time;
  endfunction
endclass
