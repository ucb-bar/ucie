// What the Trainer needs from the LTSM over PhyTrainIO. The reported state
// follows the training diagrams, a sub-state with a test or calibration ends
// only after the Trainer finishes it, actions come only in sub-states that run
// one, and each test or repeated sweep step gives one result.
//
// PART picks which piece is checked
//   0  all of PhyTrainIO. link_training_sm asserts it, trainer assumes it.
//   1  MBTrainSM's share, on its own training port
//   2  MBInitSM's share, its calibration done
//
// mbtrain and mbinit assert parts 1 and 2, and link_training_sm assumes them
// for the modules it leaves out. In those parts `state` is the code the LTSM
// would show, and `in_part` is high while the LTSM runs that module. MBTrainSM
// cannot see the Trainer's decisions, so part 1 counts its engines' results
// instead, and the engines' side is D2CStep_props. rst is the reset of
// whichever side is the DUT.

module TrainerIntf_props #(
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
  // The RunTest's test, an eye sweep or a point test
  input logic action_test,
  input logic result_valid,
  input logic result_ready,
  input logic init_cal_done,
  // PART 0, the Trainer's decision to our Tx eye sweep, Finish or Repeat
  input logic tx_dec_fire,
  input logic tx_dec_finish,
  // PART 1, a start to any requester engine, whether that is an eye
  // sweep, and the OR of their results, as MBTrainSM sees them
  input logic eng_start,
  input logic eng_sweep,
  input logic eng_done,
  input logic eng_res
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
  function automatic logic op_state(logic [4:0] s);
    return s inside {S_VALVREF, S_DATAVREF, S_VALTRAINVREF, S_DATATRAINVREF,
                     S_RXDESKEW, S_VALTRAINCENTER, S_DATATRAINCENTER1,
                     S_DATATRAINCENTER2};
  endfunction

  // Our Tx eye sweep runs in these, and its steps wait on decisions
  function automatic logic tx_init(logic [4:0] s);
    return s inside {S_VALTRAINCENTER, S_DATATRAINCENTER1,
                     S_DATATRAINCENTER2};
  endfunction

  // Legal moves, from the link training and mainband training diagrams. MBINIT
  // runs its sub-states in order, LINKSPEED also stands for the hand over to
  // LINKINIT or PHYRETRAIN, and L1/L2 is never entered.
  function automatic logic legal_arc(logic [4:0] from, logic [4:0] to);
    if (to == from) return 1'b1;
    if (to == S_TRAINERROR) return from != S_RESET;
    case (from)
      S_RESET: return to == S_SBINIT;
      S_SBINIT: return to == S_MBINIT_PARAM;
      S_MBINIT_REPAIRMB: return to == S_VALVREF;
      S_VALVREF: return to == S_DATAVREF;
      S_DATAVREF: return to == S_SPEEDIDLE;
      S_SPEEDIDLE, S_REPAIR: return to == S_TXSELFCAL;
      S_TXSELFCAL: return to == S_RXCLKCAL;
      S_RXCLKCAL: return to == S_VALTRAINCENTER;
      S_LINKSPEED: return to inside {S_SPEEDIDLE, S_REPAIR, S_TXSELFCAL,
                                     S_PHYRETRAIN, S_LINKINIT};
      S_PHYRETRAIN: return to inside {S_SPEEDIDLE, S_REPAIR, S_TXSELFCAL};
      S_LINKINIT: return to == S_ACTIVE;
      S_ACTIVE: return to == S_PHYRETRAIN;
      S_TRAINERROR: return to == S_RESET;
      default:
        return (from inside {[S_MBINIT_PARAM:S_MBINIT_REPAIRMB],
                             [S_VALTRAINCENTER:S_DATATRAINCENTER2]}) &&
               to == from + 5'd1;
    endcase
  endfunction

  logic [4:0] prev_state;
  always_ff @(posedge clk or posedge rst)
    if (rst) prev_state <= S_RESET;
    else prev_state <= state;
  logic entered;
  assign entered = state != prev_state;

  logic run_fire, finish_fire;
  assign run_fire = action_valid && action_ready && action_kind == RUN_TEST;
  assign finish_fire =
    action_valid && action_ready && action_kind == FINISH_STATE;
  logic result_fire;
  assign result_fire = result_valid && result_ready;

  // What has happened in this sub-state, up to the previous cycle
  logic finished_q, init_done_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      finished_q <= 1'b0;
      init_done_q <= 1'b0;
    end else begin
      finished_q <= (!entered && finished_q) || finish_fire;
      init_done_q <= (!entered && init_done_q) || init_cal_done;
    end

  // A RunTest taken in this sub-state, until its FinishState
  logic run_open;
  always_ff @(posedge clk or posedge rst)
    if (rst) run_open <= 1'b0;
    else if (entered || finish_fire) run_open <= 1'b0;
    else if (run_fire) run_open <= 1'b1;

  // A result is owed for each RunTest, and for each step of our Tx eye
  // sweep the Trainer repeats
  logic res_owed;
  always_ff @(posedge clk or posedge rst)
    if (rst) res_owed <= 1'b0;
    else if (entered || finish_fire) res_owed <= 1'b0;
    else if (run_fire || tx_dec_fire && !tx_dec_finish) res_owed <= 1'b1;
    else if (result_fire) res_owed <= 1'b0;

  // A result of our Tx eye sweep taken since the Trainer's last decision.
  // A decision in the cycle a result is taken answers the one before.
  logic run_sweep, dec_due;
  always_ff @(posedge clk or posedge rst)
    if (rst) run_sweep <= 1'b0;
    else if (run_fire) run_sweep <= action_test;
  always_ff @(posedge clk or posedge rst)
    if (rst) dec_due <= 1'b0;
    else if (entered) dec_due <= 1'b0;
    else if (result_fire && run_sweep && tx_init(state)) dec_due <= 1'b1;
    else if (tx_dec_fire) dec_due <= 1'b0;

  // An engine test MBTrainSM started, up to its done
  logic eng_busy;
  always_ff @(posedge clk or posedge rst)
    if (rst) eng_busy <= 1'b0;
    else if (eng_busy && eng_done) eng_busy <= 1'b0;
    else if (eng_start) eng_busy <= 1'b1;

  // MBTrainSM passes on each engine result once. One may wait while the last is
  // still offered, so up to two are owed. An action needs none owed, so it
  // restarts the count.
  logic eng_res_q, eng_rise;
  logic [1:0] eng_new;
  assign eng_rise = eng_res && !eng_res_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      eng_res_q <= 1'b0;
      eng_new <= '0;
    end else begin
      eng_res_q <= eng_res;
      if (entered || run_fire || finish_fire) eng_new <= {1'b0, eng_rise};
      else if (eng_rise && !result_fire && eng_new != 2'd3)
        eng_new <= eng_new + 2'd1;
      else if (!eng_rise && result_fire && eng_new != '0)
        eng_new <= eng_new - 2'd1;
    end

  // ==========================================================================
  // Properties
  // ==========================================================================
  property p_arc;
    legal_arc(prev_state, state);
  endproperty
  // A sub-state with a test, TXSELFCAL and RXCLKCAL end only after a
  // FinishState, or in error
  property p_leave_finish;
    entered && (op_state(prev_state) ||
                prev_state inside {S_TXSELFCAL, S_RXCLKCAL}) |->
      finished_q || state == S_TRAINERROR;
  endproperty
  // MBINIT.CAL ends only after the Trainer says done, or in error
  property p_leave_cal;
    entered && prev_state == S_MBINIT_CAL |->
      init_done_q || state == S_TRAINERROR;
  endproperty
  // An action is taken only in a sub-state that runs one
  property p_action_ready;
    disable iff (rst || !in_part)
    action_ready |-> op_state(state) || state inside {S_TXSELFCAL, S_RXCLKCAL};
  endproperty
  // A result comes only for a RunTest in this sub-state, or for a step of
  // our Tx eye sweep the Trainer repeated, one each
  property p_result;
    disable iff (rst || !in_part)
    result_valid |-> res_owed && !entered;
  endproperty
  // The Trainer decides a step of our Tx eye sweep only after taking its
  // result, which the Trainer owes the LTSM
  property p_dec_after_result;
    tx_dec_fire |-> dec_due;
  endproperty
  // MBTrainSM gives a result only for a new engine result in a test the Trainer
  // ran. It acts only with no result offered and no engine test running, and
  // starts an engine only on a RunTest of that kind in a sub-state with a test,
  // or for LINKSPEED's own test.
  property p_result_mbt;
    disable iff (rst || !in_part)
    result_valid |-> run_open && !entered && eng_new != '0;
  endproperty
  property p_action_clear;
    disable iff (rst || !in_part)
    action_ready |-> !result_valid && !eng_busy;
  endproperty
  property p_eng_start;
    disable iff (rst || !in_part)
    eng_start |-> op_state(state) && run_fire && eng_sweep == action_test ||
                  state == S_LINKSPEED;
  endproperty

  if (PART == 0 && LTSM_IS_DUT) begin : g_ltsm
    assert_trn_arc: assert property (p_arc);
    assert_trn_leave_finish: assert property (p_leave_finish);
    assert_trn_leave_cal: assert property (p_leave_cal);
    assert_trn_action_ready: assert property (p_action_ready);
    assert_trn_result: assert property (p_result);
    assume_trn_dec_after_result: assume property (p_dec_after_result);
  end else if (PART == 0) begin : g_trainer
    assume_trn_arc: assume property (p_arc);
    assume_trn_leave_finish: assume property (p_leave_finish);
    assume_trn_leave_cal: assume property (p_leave_cal);
    assume_trn_action_ready: assume property (p_action_ready);
    assume_trn_result: assume property (p_result);
    assert_trn_dec_after_result: assert property (p_dec_after_result);
  end else if (PART == 1 && LTSM_IS_DUT) begin : g_mbtrain
    assert_trn_mbt_leave_finish: assert property (p_leave_finish);
    assert_trn_mbt_action_ready: assert property (p_action_ready);
    assert_trn_mbt_result: assert property (p_result_mbt);
    assert_trn_mbt_eng_start: assert property (p_eng_start);
    assert_trn_mbt_action_clear: assert property (p_action_clear);
  end else if (PART == 1) begin : g_ltsm_mbt
    assume_trn_mbt_leave_finish: assume property (p_leave_finish);
    assume_trn_mbt_action_ready: assume property (p_action_ready);
    assume_trn_mbt_result: assume property (p_result_mbt);
    assume_trn_mbt_eng_start: assume property (p_eng_start);
    assume_trn_mbt_action_clear: assume property (p_action_clear);
  end else if (LTSM_IS_DUT) begin : g_mbinit
    assert_trn_mbi_leave_cal: assert property (p_leave_cal);
  end else begin : g_ltsm_mbi
    assume_trn_mbi_leave_cal: assume property (p_leave_cal);
  end

endmodule
