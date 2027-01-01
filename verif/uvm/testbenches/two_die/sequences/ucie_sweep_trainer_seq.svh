// Trains with eye width sweeps in place of point tests. A sweep of the local
// clock tests one phase, since the controller ends it after each result. In the
// steps of the Receiver the remote moves its clock and reports the eye.
class ucie_sweep_trainer_seq extends ucie_full_trainer_seq;
  localparam string EDGES       = "train_edges_left";
  localparam string PARTNER_EYE = "param_partner_tx_vswing";

  // Remote's sweep in progress, its phases still to test, and the position
  // to which the local clock returns
  local lane_sweep partner_points;
  local int        phases [$];
  local int        home;

  `uvm_object_utils(ucie_sweep_trainer_seq)

  function new(string name = "");
    super.new(name);
    own_job = TrainingJobEyeSweep;
  endfunction

  virtual task train(ltsm_state_e state);
    case (state)
      LtsmStateValTrainCenter,
      LtsmStateDataTrainCenter1,
      LtsmStateDataTrainCenter2: super.train(state);
      LtsmStateValVref,
      LtsmStateDataVref,
      LtsmStateValTrainVref,
      LtsmStateDataTrainVref,
      LtsmStateRxDeskew:         measure_receiver(state);
      default:             ;
    endcase
  endtask

  // Remote sweeps its clock over the local Receiver and reports the edges.
  // The reference and the Lane delays stay as they are.
  local task measure_receiver(ltsm_state_e state);
    train_log      partner  = cfg.log[0] == log ? cfg.log[1] : cfg.log[0];
    int unsigned   answered = partner.sweeps_answered;
    uvm_reg_data_t eye;
    logic [7:0]    left_edge, right;
    int unsigned steps;
    realtime     start = $realtime;
    submit_job(state, TrainingJobEyeSweep, ClockPhaseCenter);
    wait_for_sweeps(state);

    // Sweep that was cut off has no result. The same applies to a die in
    // reset or one whose training ended in TRAINERROR
    if (log.taken_down || cfg.link_cfg[log.die_index].was_cut(start) ||
        log.broken_off_since(start)) return;

    // Edges below have the same information as the local results. If those
    // stayed in the queue, they would be used as the results of the next test.
    if (!$test$plusargs("KEEP_SWEEP_RESULTS")) take_all_results(steps);
    read_word(PARTNER_EYE, eye);
    left_edge = field_of(eye, PARTNER_EYE, "partner_eye_left");
    right     = field_of(eye, PARTNER_EYE, "partner_eye_right");
    if (partner.sweeps_answered != answered + 1)
      `uvm_error("sweep_cut", $sformatf(
        "expected the remote to answer one sweep in %s, it answered %0d",
        state.name(), partner.sweeps_answered - answered))
    if (!field_of(eye, PARTNER_EYE, "partner_eye_valid") ||
        left_edge != partner.told_left || right != partner.told_right)
      `uvm_error("partner_eye_edges", $sformatf(
        "expected edges %0d and %0d from the remote in %s, actual %0d and %0d",
        partner.told_left, partner.told_right, state.name(), left_edge, right))
    log.note($sformatf("the remote's clock passes from %0d to %0d", left_edge,
                       right), "nothing to move");
  endtask

  // Ending the step while the remote's sweep waits for the local clock would
  // end its sweep
  local task wait_for_sweeps(ltsm_state_e state);
    uvm_reg_data_t sts;
    realtime       start = $realtime;
    bit            busy  = 1;
    while (busy && !log.taken_down &&
           $realtime < start + time_limit()) begin
      read_word(TRAIN_CTRL, sts);
      serve_partner(sts);
      busy = field_of(sts, TRAIN_CTRL, "train_sts_job_busy") ||
             partner_points != null;
    end
    if (busy && !log.taken_down)
      `uvm_error("sweeps_never_end",
        {"the sweeps of ", state.name(), " never ended"})
  endtask

  // First result belongs to the current clock position, and each later one
  // to the phase set before it
  protected virtual task answer_sweep();
    test_result_t unused;
    for (int i = 0; i < RESULT_POLLS && !partner_result.valid &&
         !log.taken_down; i++) take_result(unused);
    if (log.taken_down) return;
    if (!partner_result.valid)
      `uvm_error("partner_waits", "the remote's sweep waits without a result")
    if (partner_points == null) start_partner_sweep();
    else partner_points.add(phases.pop_front(), partner_result.lanes);
    partner_result = '{default: 0};
    if (phases.size() == 0) begin
      end_partner_sweep();
      return;
    end
    move_clock(phases[0]);
    pulse_field(TRAIN_CTRL, "train_ctrl_repeat");
  endtask

  local function void start_partner_sweep();
    partner_points = lane_sweep::type_id::create("partner_points");
    home           = position;
    line.get_points(cfg.phase_step_taps, phases);
    if (eye_known && (partner_result.lanes & whole_lanes()) != whole_lanes())
      `uvm_error("partner_eye_center", $sformatf(
        "expected our clock to pass where it was centered in %s, Lanes 0x%0h pass",
        log.state().name(), partner_result.lanes))
  endfunction

  local task end_partner_sweep();
    lane_sweep::window_t eye;
    if (line.is_circle()) begin
      partner_points.bridge();
      partner_points.repeat_after(line.length());
    end
    eye = partner_points.around(group_of(log.state()), home);
    compare_eyes(partner_points.around(whole_lanes(), home));
    log.told_left  = eye.low / line.edge_unit();
    log.told_right = eye.high / line.edge_unit();
    log.sweeps_answered++;
    write_field(EDGES, "train_edges_left", log.told_left);
    write_field(EDGES, "train_edges_right", log.told_right);
    move_clock(home);
    log.remark($sformatf("for the remote %s, passing %0d to %0d",
                         partner_points.map(group_of(log.state())), eye.low,
                         eye.high));
    partner_points = null;
    pulse_field(TRAIN_CTRL, "train_ctrl_finish");
  endtask

  // Both sweeps move the same clock over the same Receiver, so they have to
  // show the same eye
  local function void compare_eyes(lane_sweep::window_t eye);
    lane_sweep::window_t local_window;
    int                  step = line.widest_step(cfg.phase_step_taps);
    if (!eye_known) return;
    local_window = sweep.around(whole_lanes(), home);
    if (!is_same_edge(local_window.low_known, local_window.low, eye.low_known, eye.low, step) ||
        !is_same_edge(local_window.high_known, local_window.high, eye.high_known, eye.high, step))
      `uvm_error("partner_eye_own", $sformatf(
        "expected the eye of our own sweep in %s, %0d to %0d, actual %0d to %0d",
        log.state().name(), local_window.low, local_window.high, eye.low, eye.high))
  endfunction

  local static function bit is_same_edge(
    bit known, int place, bit other_known, int other, int step
  );
    if (!known || !other_known) return known == other_known;
    return place - other <= step && other - place <= step;
  endfunction

  // Wire that the test opened since the local sweep can't show the same eye
  local function lane_sweep::lanes_t whole_lanes();
    return group_of(log.state()) &
           ~lane_sweep::lanes_t'(cfg.link_cfg[log.die_index].link_vif.broken);
  endfunction

  local function lane_sweep::lanes_t group_of(ltsm_state_e state);
    return state inside {LtsmStateValVref, LtsmStateValTrainVref} ? VALID_ONLY :
                                                        data_and_valid();
  endfunction
endclass
