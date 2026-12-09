// What MBTrainSM promises the LTSM. mbtrain asserts it, and link_training_sm,
// which leaves MBTrainSM out, assumes it.

module MBTrainToLtsm_props #(
  parameter bit MBTRAIN_IS_DUT = 1'b1,
  parameter int MIN_RUN = 32
) (
  input logic clk,
  input logic rst,
  input logic in_mbtrain,
  input logic start,
  // The LTSM is still training. It may give up for reasons the module cannot
  // see, like a tuner failure or the remote's TRAINERROR.
  input logic live,
  input logic done,
  input logic goto_valid,
  input logic [1:0] goto,
  input logic step,
  input logic stall,
  input logic paused,
  input logic freq_valid,
  input logic clear_retrain,
  input logic tx_width,
  input logic rx_width,
  input logic error,
  input logic [3:0] state,
  input logic phy_in_retrain,
  // The forwarded clock and Track asked for in the remote's RXCLKCAL
  input logic fwclk,
  input logic trk,
  // The widths it reads and writes, and whether the package is x8
  input logic [2:0] local_lanes,
  input logic [2:0] remote_lanes,
  input logic [2:0] new_local,
  input logic [2:0] new_remote,
  input logic by8,
  // The D2C engines it starts. Starts and dones of the four requesters, Tx
  // point, Tx eye, Rx point and Rx eye, then the four responders' starts.
  input logic [3:0] req_start,
  input logic [3:0] req_done,
  input logic [3:0] rsp_start,
  // The sideband packet offered to both halves, and each half's claim
  input logic sb_rx_valid,
  input logic [127:0] sb_rx_data,
  input logic req_rx_ready,
  input logic rsp_rx_ready
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [3:0] SPEEDIDLE = 4'd2, RXCLKCAL = 4'd4,
    TO_PHYRETRAIN = 4'd13, TO_LINKINIT = 4'd14, LINKSPEED_S = 4'd11;

  // Once the LTSM stops MBTRAIN on a timeout or error, it ignores the module
  // until RESET. It reads widths only in MBTRAIN, and reads the hand over the
  // cycle before its TRAINERROR request, so the hand over must hold until then.
  logic gone, in_q, give_up, off;
  logic [3:0] state_l;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      gone <= 1'b0;
      in_q <= 1'b0;
      state_l <= '0;
    end else begin
      if (give_up || in_mbtrain && error) gone <= 1'b1;
      in_q <= in_mbtrain;
      state_l <= state;
    end
  assign give_up = in_mbtrain && (!start && !done || !live) ||
    in_q && !in_mbtrain && !(state_l inside {TO_PHYRETRAIN, TO_LINKINIT});
  assign off = gone || give_up;

  function automatic logic pkg_code(logic [2:0] code);
    return by8 ? code inside {3'b011, 3'b100, 3'b101}
               : code inside {3'b001, 3'b010, 3'b011};
  endfunction

  // Cycles since MBTRAIN was last entered, saturating, and 0 on the entry
  // cycle itself
  logic [5:0] run_q, run;
  assign run = in_mbtrain && !in_q ? '0 : run_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) run_q <= '0;
    else if (run != '1) run_q <= run + 6'd1;
    else run_q <= run;

  // done is the hand over, and holds until PHYRETRAIN sends it back
  property p_done;
    (done |-> state inside {TO_PHYRETRAIN, TO_LINKINIT}) and
    ($past(done) && !$past(goto_valid) |-> done);
  endproperty
  // It steps and stalls only while started. The LTSM reads both only in
  // MBTRAIN.
  property p_steps;
    disable iff (rst || off) in_mbtrain && (step || stall) |-> start;
  endproperty
  // Outside MBTRAIN, while the LTSM still hears it, it does not pause, change
  // rate or width, clear PHY_IN_RETRAIN or ask for the clock or Track
  property p_quiet;
    disable iff (rst || off) !in_mbtrain |->
      !paused && !freq_valid && !clear_retrain && !tx_width && !rx_width &&
      !fwclk && !trk && req_start == '0 && rsp_start == '0;
  endproperty
  // It hands over with no engine started and no requester test open, so nothing
  // of MBTRAIN is left on the sideband. A requester's test runs from the cycle
  // after its start to its done.
  logic [3:0] req_busy;
  always_ff @(posedge clk or posedge rst)
    if (rst) req_busy <= '0;
    else req_busy <= req_busy & ~req_done | ~req_busy & req_start;
  // At most one of its own tests on each of the pattern writer and reader, and
  // none while a responder on the same one is started. Rx tests and Tx
  // responders read, Tx tests and Rx responders write.
  logic [1:0] rd_req, wr_req;
  logic ran;
  always_ff @(posedge clk or posedge rst)
    if (rst) ran <= 1'b0;
    else if (start) ran <= 1'b1;
  assign rd_req = req_start[3:2] | req_busy[3:2];
  assign wr_req = req_start[1:0] | req_busy[1:0];
  property p_one_engine;
    disable iff (rst || off)
      $countones(rd_req) <= 1 && !(|rd_req && |rsp_start[1:0]) &&
      $countones(wr_req) <= 1 && !(|wr_req && |rsp_start[3:2]) &&
      $countones(req_start) <= 1;
  endproperty
  // Each sub-state runs its tests from the side the spec gives. Centering is Tx
  // initiated, Vref and deskew Rx initiated, and LINKSPEED runs a Tx point
  // test.
  property p_engine_side;
    disable iff (rst || off)
      (|req_start[1:0] |-> state inside {4'd5, 4'd7, 4'd10, LINKSPEED_S}) and
      (req_start[1] |-> state != LINKSPEED_S) and
      (|req_start[3:2] |-> state inside {4'd0, 4'd1, 4'd6, 4'd8, 4'd9});
  endproperty
  // It writes no Rx width while one of its Rx tests or a Tx responder may
  // hold the pattern reader, as the reader decodes the lanes with it
  property p_width_quiet;
    disable iff (rst || off)
      rx_width |-> rd_req == '0 && rsp_start[1:0] == '0;
  endproperty
  // It asks for no new rate while one of its Tx tests or an Rx responder
  // may hold the pattern writer, which runs at the rate's clock
  property p_rate_quiet;
    disable iff (rst || off)
      freq_valid |-> wr_req == '0 && rsp_start[3:2] == '0;
  endproperty
  // It starts nothing, writes no width and is not done before its first
  // start
  property p_idle;
    !(ran || start) |->
      req_start == '0 && rsp_start == '0 && !done && !tx_width && !rx_width;
  endproperty
  property p_engines_idle;
    disable iff (rst || off)
      state inside {TO_PHYRETRAIN, TO_LINKINIT} |->
        req_start == '0 && req_busy == '0 && rsp_start == '0;
  endproperty
  // A width it writes is a Logical Lane Map code of the package, or 000b when
  // no degrade is possible, which leads to TRAINERROR
  property p_width_code;
    disable iff (rst || off)
      (tx_width |-> pkg_code(new_local) || new_local == '0) and
      (rx_width |-> pkg_code(new_remote) || new_remote == '0);
  endproperty
  // A 000b width is never handed over, as the error that follows it stops
  // MBTRAIN first
  logic none_now, none_l;
  assign none_now = tx_width && new_local == '0 || rx_width && new_remote == '0;
  always_ff @(posedge clk or posedge rst)
    if (rst) none_l <= 1'b0;
    else if (goto_valid) none_l <= 1'b0;
    else if (none_now) none_l <= 1'b1;
  property p_none_kept;
    disable iff (rst || off)
      state inside {TO_PHYRETRAIN, TO_LINKINIT} |-> !none_l && !none_now;
  endproperty
  // The clock and Track for the remote's RXCLKCAL run in that state alone,
  // while the LTSM still hears it
  property p_clk_where;
    disable iff (rst || off) fwclk || trk |-> state == RXCLKCAL;
  endproperty
  // A new rate is asked for in SPEEDIDLE alone
  property p_rate;
    freq_valid |-> state == SPEEDIDLE;
  endproperty
  // An error is raised only in MBTRAIN, and never while paused
  property p_error;
    disable iff (rst || off)
      ($rose(error) |-> in_mbtrain) and (error |-> !paused);
  endproperty
  // Both Lane maps give one width as it hands over to LINKINIT, which
  // LogicalPhy checks in Active, and no width is written then
  function automatic logic [4:0] width_of(logic [2:0] code);
    case (code)
      3'b011: return by8 ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction
  property p_width_match;
    disable iff (rst || off)
      in_mbtrain && state == TO_LINKINIT |->
        width_of(local_lanes) == width_of(remote_lanes) && !tx_width &&
        !rx_width;
  endproperty
  // It claims only an offered MBTRAIN message, in one half only, so no other
  // client gets the same packet. Subcodes stop at 21h. B5h and BAh with 22h are
  // the runtime recal pair a recal flow may still have in flight.
  property p_claim;
    req_rx_ready || rsp_rx_ready |->
      sb_rx_valid && sb_rx_data[21:14] inside {8'hB5, 8'hBA} &&
      sb_rx_data[39:32] <= 8'h21 && !(req_rx_ready && rsp_rx_ready);
  endproperty
  // It clears PHY_IN_RETRAIN before it hands over to LINKINIT
  property p_clear;
    in_mbtrain && state == TO_LINKINIT |-> !phy_in_retrain;
  endproperty

  // MBTRAIN is a chain of sideband handshakes, so the hand over to LINKINIT
  // comes at least MIN_RUN cycles after entry, even after the LTSM stops it.
  // This spaces the LTSM's scrambler reset pulses.
  property p_min_run;
    in_mbtrain && state == TO_LINKINIT |-> run >= MIN_RUN;
  endproperty

  // The LTSM restarts its 8 ms timer on each step or Stall, so a step must come
  // with every sub-state move, give or take a cycle. Then each sub-state times
  // out on its own.
  logic moved;
  assign moved = state != state_l;
  property p_step_moves;
    disable iff (rst || off) in_mbtrain && step |-> ##[0:1] moved;
  endproperty
  property p_move_steps;
    disable iff (rst || off) in_mbtrain && in_q && moved |->
      step || $past(step);
  endproperty

  // Its sub-state sits at VALVREF until started and moves only along the
  // mainband training diagram. A hand over is left only through a goto.
  localparam logic [3:0] TXSELFCAL = 4'd3, LINKSPEED = 4'd11, REPAIR = 4'd12;
  function automatic logic mbt_arc(logic [3:0] f, logic [3:0] t);
    if (t == f) return 1'b1;
    case (f)
      LINKSPEED: return t inside {SPEEDIDLE, REPAIR, TXSELFCAL, TO_PHYRETRAIN,
                                  TO_LINKINIT};
      REPAIR: return t == TXSELFCAL;
      TO_PHYRETRAIN, TO_LINKINIT: return t inside {SPEEDIDLE, REPAIR,
                                                   TXSELFCAL};
      default: return f < LINKSPEED && t == f + 4'd1;
    endcase
  endfunction
  logic [3:0] state_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) state_q <= '0;
    else state_q <= state;
  property p_state_idle;
    !ran |-> state == '0;
  endproperty
  property p_state_arc;
    mbt_arc(state_q, state);
  endproperty
  // It moves only while started or on a goto, until the LTSM stops it
  property p_state_moves;
    disable iff (rst || off)
    state != state_q |-> $past(start) || $past(goto_valid);
  endproperty

  // A hand over is left only on a goto and lands on its target the next cycle,
  // so the LTSM sees the target the cycle it enters MBTRAIN.
  property p_goto_move;
    (state_q inside {TO_PHYRETRAIN, TO_LINKINIT} && state != state_q |->
       $past(goto_valid)) and
    ($past(goto_valid && !off && state inside {TO_PHYRETRAIN, TO_LINKINIT})
     |-> state == ($past(goto) == 2'd0 ? SPEEDIDLE :
                   $past(goto) == 2'd1 ? TXSELFCAL : REPAIR));
  endproperty

  // A defined sub-state, VALVREF to the hand over to LINKINIT, at any time
  property p_state_legal;
    disable iff (1'b0) state <= TO_LINKINIT;
  endproperty
  // Its reset is asynchronous, so while held it reports nothing
  property p_reset_idle;
    disable iff (1'b0) rst |->
      state == '0 && !done && !error && !step && !stall && !paused &&
      !freq_valid && !clear_retrain && !tx_width && !rx_width &&
      req_start == '0 && rsp_start == '0;
  endproperty

  if (MBTRAIN_IS_DUT) begin : g_mbtrain
    assert_mtl_state_legal: assert property (p_state_legal);
    assert_mtl_reset_idle: assert property (p_reset_idle);
    assert_mtl_state_idle: assert property (p_state_idle);
    assert_mtl_state_arc: assert property (p_state_arc);
    assert_mtl_state_moves: assert property (p_state_moves);
    assert_mtl_goto_move: assert property (p_goto_move);
    assert_mtl_done: assert property (p_done);
    assert_mtl_steps: assert property (p_steps);
    assert_mtl_quiet: assert property (p_quiet);
    assert_mtl_engines_idle: assert property (p_engines_idle);
    assert_mtl_one_engine: assert property (p_one_engine);
    assert_mtl_engine_side: assert property (p_engine_side);
    assert_mtl_idle: assert property (p_idle);
    assert_mtl_width_quiet: assert property (p_width_quiet);
    assert_mtl_rate_quiet: assert property (p_rate_quiet);
    assert_mtl_rate: assert property (p_rate);
    assert_mtl_error: assert property (p_error);
    assert_mtl_clear: assert property (p_clear);
    assert_mtl_width_match: assert property (p_width_match);
    assert_mtl_claim: assert property (p_claim);
    assert_mtl_min_run: assert property (p_min_run);
    assert_mtl_clk_where: assert property (p_clk_where);
    assert_mtl_width_code: assert property (p_width_code);
    assert_mtl_none_kept: assert property (p_none_kept);
    assert_mtl_step_moves: assert property (p_step_moves);
    assert_mtl_move_steps: assert property (p_move_steps);
    cover_mtl_step: cover property (in_mbtrain && step ##1 step [->1]);
  end else begin : g_ltsm
    assume_mtl_state_legal: assume property (p_state_legal);
    assume_mtl_reset_idle: assume property (p_reset_idle);
    assume_mtl_state_idle: assume property (p_state_idle);
    assume_mtl_state_arc: assume property (p_state_arc);
    assume_mtl_state_moves: assume property (p_state_moves);
    assume_mtl_goto_move: assume property (p_goto_move);
    assume_mtl_done: assume property (p_done);
    assume_mtl_steps: assume property (p_steps);
    assume_mtl_quiet: assume property (p_quiet);
    assume_mtl_engines_idle: assume property (p_engines_idle);
    assume_mtl_one_engine: assume property (p_one_engine);
    assume_mtl_engine_side: assume property (p_engine_side);
    assume_mtl_idle: assume property (p_idle);
    assume_mtl_width_quiet: assume property (p_width_quiet);
    assume_mtl_rate_quiet: assume property (p_rate_quiet);
    assume_mtl_rate: assume property (p_rate);
    assume_mtl_error: assume property (p_error);
    assume_mtl_clear: assume property (p_clear);
    assume_mtl_width_match: assume property (p_width_match);
    assume_mtl_claim: assume property (p_claim);
    assume_mtl_min_run: assume property (p_min_run);
    assume_mtl_clk_where: assume property (p_clk_where);
    assume_mtl_width_code: assume property (p_width_code);
    assume_mtl_none_kept: assume property (p_none_kept);
    assume_mtl_step_moves: assume property (p_step_moves);
    assume_mtl_move_steps: assume property (p_move_steps);
  end

endmodule
