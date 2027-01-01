// Trainer's obligations to the LTSM over PhyTrainIO. The reported state
// follows the training diagrams, a sub-state with a test or calibration ends
// only after the Trainer finishes it, actions come only in sub-states that run
// one, and each test or repeated sweep step gives one result.
//
// PART selects which part is checked
//   0  all of PhyTrainIO. link_training_sm asserts it, trainer assumes it.
//   1  MBTrainSM's share, on its own training port
//   2  MBInitSM's share, its calibration done
//
// mbtrain and mbinit assert parts 1 and 2, and link_training_sm assumes them
// for the modules it leaves out. In those parts `state` is the code the LTSM
// would show, and `in_part` is high while the LTSM runs that module. MBTrainSM
// cannot observe the Trainer's decisions, so part 1 counts its engines' results
// instead, and the engines' side is d2c_step_props. rst is the reset of
// whichever side is the DUT.

module trainer_intf_props #(
  parameter bit LTSM_IS_DUT = 1'b1,
  parameter int PART = 0
) (
  input logic clk,
  input logic rst,
  input logic in_part,
  input logic [4:0] state,
  input logic action_valid,
  input logic action_ready,
  input logic action_kind,

  // RunTest's test, an eye sweep or a point test
  input logic action_test,
  input logic result_valid,
  input logic result_ready,
  input logic init_cal_done,

  // For PART 0, the Trainer's decision for this side's Tx eye sweep, Finish or
  // Repeat
  input logic tx_sweep_decision_accepted,
  input logic tx_sweep_decision_is_finish,

  // PART 1, a start to any requester engine, whether that is an eye
  // sweep, and the OR of their results, as MBTrainSM sees them
  input logic engine_start,
  input logic engine_is_sweep,
  input logic engine_done,
  input logic engine_results_valid
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [4:0] S_RESET = 5'h00, S_SBINIT = 5'h01;
  localparam logic [4:0] S_MBINIT_PARAM = 5'h02, S_MBINIT_CAL = 5'h03;
  localparam logic [4:0] S_MBINIT_REPAIRMB = 5'h07;
  localparam logic [4:0] S_VALVREF = 5'h08, S_DATAVREF = 5'h09;
  localparam logic [4:0] S_SPEEDIDLE = 5'h0A;
  localparam logic [4:0] S_TXSELFCAL = 5'h0B, S_RXCLKCAL = 5'h0C;
  localparam logic [4:0] S_VALTRAINCENTER = 5'h0D, S_VALTRAINVREF = 5'h0E;
  localparam logic [4:0] S_DATATRAINCENTER1 = 5'h0F;
  localparam logic [4:0] S_DATATRAINVREF = 5'h10, S_RXDESKEW = 5'h11;
  localparam logic [4:0] S_DATATRAINCENTER2 = 5'h12, S_LINKSPEED = 5'h13;
  localparam logic [4:0] S_REPAIR = 5'h14, S_PHYRETRAIN = 5'h15;
  localparam logic [4:0] S_LINKINIT = 5'h16, S_ACTIVE = 5'h17;
  localparam logic [4:0] S_TRAINERROR = 5'h18;
  localparam logic RUN_TEST = 1'b0, FINISH_STATE = 1'b1;

  // LINKSPEED's test is MBTrainSM's own, so it is not one of these
  function automatic logic is_test_state(logic [4:0] ltsm_state);
    return ltsm_state inside {S_VALVREF, S_DATAVREF, S_VALTRAINVREF,
        S_DATATRAINVREF,
                     S_RXDESKEW, S_VALTRAINCENTER, S_DATATRAINCENTER1,
                     S_DATATRAINCENTER2};
  endfunction

  // This side's Tx eye sweep runs in these, and its steps wait for decisions
  function automatic logic is_tx_sweep_state(logic [4:0] ltsm_state);
    return ltsm_state inside {S_VALTRAINCENTER, S_DATATRAINCENTER1,
                     S_DATATRAINCENTER2};
  endfunction

  // Legal moves, from the link training and mainband training diagrams. MBINIT
  // runs its sub-states in order, LINKSPEED also represents the handover to
  // LINKINIT or PHYRETRAIN, and L1/L2 is never entered.
  function automatic logic is_legal_arc(logic [4:0] from, logic [4:0] to);
    if (to == from) return 1'b1;

    // From RESET too, while RDI is in LinkError
    if (to == S_TRAINERROR) return 1'b1;
    case (from)
      S_RESET: return to == S_SBINIT;
      S_SBINIT: return to == S_MBINIT_PARAM;
      S_MBINIT_REPAIRMB: return to == S_VALVREF;
      S_VALVREF: return to == S_DATAVREF;
      S_DATAVREF: return to == S_SPEEDIDLE;
      S_SPEEDIDLE, S_REPAIR: return to == S_TXSELFCAL;
      S_TXSELFCAL: return to == S_RXCLKCAL;
      S_RXCLKCAL: return to == S_VALTRAINCENTER;
      S_LINKSPEED: begin
        return to inside {S_SPEEDIDLE, S_REPAIR, S_TXSELFCAL,
                                       S_PHYRETRAIN, S_LINKINIT};
      end
      S_PHYRETRAIN: return to inside {S_SPEEDIDLE, S_REPAIR, S_TXSELFCAL};
      S_LINKINIT: return to == S_ACTIVE;
      S_ACTIVE: return to == S_PHYRETRAIN;
      S_TRAINERROR: return to == S_RESET;
      default: begin
        return (from inside {[S_MBINIT_PARAM:S_MBINIT_REPAIRMB],
                             [S_VALTRAINCENTER:S_DATATRAINCENTER2]}) &&
               to == from + 5'd1;
      end
    endcase
  endfunction

  logic [4:0] prev_state;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) prev_state <= S_RESET;
    else prev_state <= state;
  end
  logic state_entered;
  assign state_entered = state != prev_state;

  logic run_test_accepted, finish_accepted;
  assign run_test_accepted = action_valid && action_ready &&
      action_kind == RUN_TEST;
  assign finish_accepted =
    action_valid && action_ready && action_kind == FINISH_STATE;
  logic result_accepted;
  assign result_accepted = result_valid && result_ready;

  // Events in this sub-state, up to the previous cycle
  logic finish_seen_q, init_cal_done_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      finish_seen_q <= 1'b0;
      init_cal_done_q <= 1'b0;
    end else begin
      finish_seen_q <= (!state_entered && finish_seen_q) || finish_accepted;
      init_cal_done_q <= (!state_entered && init_cal_done_q) || init_cal_done;
    end
  end

  // RunTest taken in this sub-state, until its FinishState
  logic run_test_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) run_test_active <= 1'b0;
    else if (state_entered || finish_accepted) run_test_active <= 1'b0;
    else if (run_test_accepted) run_test_active <= 1'b1;
  end

  // Result is owed for each RunTest, and for each step of this side's Tx eye
  // sweep that the Trainer repeats
  logic result_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) result_pending <= 1'b0;
    else if (state_entered || finish_accepted) result_pending <= 1'b0;
    else if (run_test_accepted ||
        tx_sweep_decision_accepted && !tx_sweep_decision_is_finish) begin
      result_pending <= 1'b1;
    end else if (result_accepted) result_pending <= 1'b0;
  end

  // Result of this side's Tx eye sweep was accepted since the Trainer's last
  // decision. A decision in the cycle in which a result is accepted answers the
  // previous result.
  logic run_test_is_sweep, decision_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) run_test_is_sweep <= 1'b0;
    else if (run_test_accepted) run_test_is_sweep <= action_test;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) decision_pending <= 1'b0;
    else if (state_entered) decision_pending <= 1'b0;
    else if (result_accepted && run_test_is_sweep && is_tx_sweep_state(state)) begin
      decision_pending <= 1'b1;
    end else if (tx_sweep_decision_accepted) decision_pending <= 1'b0;
  end

  // Engine test MBTrainSM started, up to its done
  logic engine_test_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) engine_test_active <= 1'b0;
    else if (engine_test_active && engine_done) engine_test_active <= 1'b0;
    else if (engine_start) engine_test_active <= 1'b1;
  end

  // MBTrainSM passes on each engine result once. One may wait while the
  // previous one is still offered, so up to two are owed. An action requires
  // none owed, so it restarts the count.
  logic engine_results_valid_q, engine_results_rise;
  logic [1:0] new_engine_results;
  assign engine_results_rise = engine_results_valid && !engine_results_valid_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      engine_results_valid_q <= 1'b0;
      new_engine_results <= '0;
    end else begin
      engine_results_valid_q <= engine_results_valid;
      if (state_entered || run_test_accepted || finish_accepted) begin
        new_engine_results <= {1'b0, engine_results_rise};
      end else if (engine_results_rise && !result_accepted &&
          new_engine_results != 2'd3) begin
        new_engine_results <= new_engine_results + 2'd1;
      end else if (!engine_results_rise && result_accepted &&
          new_engine_results != '0) begin
        new_engine_results <= new_engine_results - 2'd1;
      end
    end
  end

  ////////////////
  // Properties //
  ////////////////
  property p_interface_ltsm_state_arcs;
    is_legal_arc(prev_state, state);
  endproperty

  // Substate with a test, TXSELFCAL and RXCLKCAL end only after a
  // FinishState, or on an error
  property p_mbtrain_state_exit_after_finish;
    state_entered && (is_test_state(prev_state) ||
                prev_state inside {S_TXSELFCAL, S_RXCLKCAL}) |->
      finish_seen_q || state == S_TRAINERROR;
  endproperty

  // MBINIT.CAL ends only after the Trainer reports done, or on an error
  property p_mbinit_cal_exit_after_cal_done;
    state_entered && prev_state == S_MBINIT_CAL |->
      init_cal_done_q || state == S_TRAINERROR;
  endproperty

  // Action is accepted only in a substate that runs one. A substate with a
  // test does not accept it in its first cycle, when the Trainer may still
  // offer the finish that the previous substate requested.
  property p_mbtrain_action_accepted_only_in_test_state;
    disable iff (rst || !in_part)
    action_ready |-> is_test_state(state) && !state_entered ||
                     state inside {S_TXSELFCAL, S_RXCLKCAL};
  endproperty

  // Result arrives only for a RunTest in this substate, or for a step of this
  // side's Tx eye sweep that the Trainer repeated, one each
  property p_interface_result_only_for_pending_test;
    disable iff (rst || !in_part)
    result_valid |-> result_pending && !state_entered;
  endproperty

  // Trainer decides a step of this side's Tx eye sweep only after it has
  // accepted the result of the step, which the Trainer owes the LTSM
  property p_interface_decision_after_result;
    tx_sweep_decision_accepted |-> decision_pending;
  endproperty

  // MBTrainSM gives a result only for a new engine result in a test that the
  // Trainer ran. It acts only with no result offered and no engine test
  // running, and starts an engine only on a RunTest of that kind in a substate
  // with a test, or for LINKSPEED's own test.
  property p_mbtrain_result_only_for_engine_result;
    disable iff (rst || !in_part)
    result_valid |->
        run_test_active && !state_entered && new_engine_results != '0;
  endproperty
  property p_mbtrain_action_accepted_only_when_idle;
    disable iff (rst || !in_part)
    action_ready |-> !result_valid && !engine_test_active;
  endproperty
  property p_mbtrain_engine_started_only_for_action;
    disable iff (rst || !in_part)
    engine_start |->
        is_test_state(state) && run_test_accepted &&
        engine_is_sweep == action_test ||
                  state == S_LINKSPEED;
  endproperty

  if (PART == 0 && LTSM_IS_DUT) begin : g_ltsm
    assert_trainer_interface_ltsm_state_arcs: assert property (
        p_interface_ltsm_state_arcs
    );

    assert_trainer_interface_state_exit_after_finish: assert property (
        p_mbtrain_state_exit_after_finish
    );

    assert_trainer_interface_cal_exit_after_cal_done: assert property (
        p_mbinit_cal_exit_after_cal_done
    );

    assert_trainer_interface_action_accepted_only_in_test_state: assert property
        (
            p_mbtrain_action_accepted_only_in_test_state
        );

    assert_trainer_interface_result_only_for_pending_test: assert property (
        p_interface_result_only_for_pending_test
    );

    assume_trainer_interface_decision_after_result: assume property (
        p_interface_decision_after_result
    );
  end else if (PART == 0) begin : g_trainer
    assume_trainer_interface_ltsm_state_arcs: assume property (
        p_interface_ltsm_state_arcs
    );

    assume_trainer_interface_state_exit_after_finish: assume property (
        p_mbtrain_state_exit_after_finish
    );

    assume_trainer_interface_cal_exit_after_cal_done: assume property (
        p_mbinit_cal_exit_after_cal_done
    );

    assume_trainer_interface_action_accepted_only_in_test_state: assume property
        (
            p_mbtrain_action_accepted_only_in_test_state
        );

    assume_trainer_interface_result_only_for_pending_test: assume property (
        p_interface_result_only_for_pending_test
    );

    assert_trainer_interface_decision_after_result: assert property (
        p_interface_decision_after_result
    );
  end else if (PART == 1 && LTSM_IS_DUT) begin : g_mbtrain
    assert_trainer_mbtrain_state_exit_after_finish: assert property (
        p_mbtrain_state_exit_after_finish
    );

    assert_trainer_mbtrain_action_accepted_only_in_test_state: assert property (
        p_mbtrain_action_accepted_only_in_test_state
    );

    assert_trainer_mbtrain_result_only_for_engine_result: assert property (
        p_mbtrain_result_only_for_engine_result
    );

    assert_trainer_mbtrain_engine_started_only_for_action: assert property (
        p_mbtrain_engine_started_only_for_action
    );

    assert_trainer_mbtrain_action_accepted_only_when_idle: assert property (
        p_mbtrain_action_accepted_only_when_idle
    );
  end else if (PART == 1) begin : g_ltsm_mbt
    assume_trainer_mbtrain_state_exit_after_finish: assume property (
        p_mbtrain_state_exit_after_finish
    );

    assume_trainer_mbtrain_action_accepted_only_in_test_state: assume property (
        p_mbtrain_action_accepted_only_in_test_state
    );

    assume_trainer_mbtrain_result_only_for_engine_result: assume property (
        p_mbtrain_result_only_for_engine_result
    );

    assume_trainer_mbtrain_engine_started_only_for_action: assume property (
        p_mbtrain_engine_started_only_for_action
    );

    assume_trainer_mbtrain_action_accepted_only_when_idle: assume property (
        p_mbtrain_action_accepted_only_when_idle
    );
  end else if (LTSM_IS_DUT) begin : g_mbinit
    assert_trainer_mbinit_cal_exit_after_cal_done: assert property (
        p_mbinit_cal_exit_after_cal_done
    );
  end else begin : g_ltsm_mbi
    assume_trainer_mbinit_cal_exit_after_cal_done: assume property (
        p_mbinit_cal_exit_after_cal_done
    );
  end

endmodule
