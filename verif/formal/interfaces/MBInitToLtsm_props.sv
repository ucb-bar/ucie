// What MBInitSM promises the LTSM. mbinit asserts it, and link_training_sm,
// which leaves MBInitSM out, assumes it.

module MBInitToLtsm_props #(
  parameter bit MBINIT_IS_DUT = 1'b1,
  parameter int NEG_W = 16
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,
  input logic error,
  input logic step,
  input logic stall,
  input logic paused,
  input logic width_valid,
  input logic [2:0] state,
  input logic interop_fail,
  input logic reversal,
  input logic negotiated,
  input logic [NEG_W-1:0] neg_bits,
  input logic adv_phase,
  // The x8 PARAM negotiated and the codes an apply writes
  input logic by8,
  input logic [2:0] tx_code,
  input logic [2:0] rx_code,
  // The Tx point test requester's start and done, and the responder's start
  input logic d2c_req_start,
  input logic d2c_req_done,
  input logic d2c_rsp_start,
  // Its own use of the pattern writer and reader
  input logic using_writer,
  input logic using_reader,
  // Its pattern writer request taken
  input logic pw_fire,
  // The rate it advertised and the one it negotiated
  input logic [3:0] loc_rate,
  input logic [3:0] neg_rate,
  // The sideband packet offered to both halves, and each half's claim
  input logic sb_rx_valid,
  input logic [127:0] sb_rx_data,
  input logic req_rx_ready,
  input logic rsp_rx_ready
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Set once a run has started
  logic ran;
  always_ff @(posedge clk or posedge rst)
    if (rst) ran <= 1'b0;
    else if (start) ran <= 1'b1;

  // Idle until its first start. It does not stop when start drops, so after
  // a run is cut short it may still act until reset.
  property p_quiet;
    !(ran || start) |->
      !step && !stall && !paused && !width_valid && !done && !error &&
      !interop_fail && !negotiated && !d2c_req_start && !d2c_rsp_start &&
      !using_writer && !using_reader;
  endproperty
  // done comes only at the end of REPAIRMB, and it and what was negotiated hold
  // until reset
  property p_done;
    (done |-> state >= 3'd5) and ($past(done) |-> done);
  endproperty
  property p_held;
    $past(done) |->
      $stable({state, reversal, interop_fail, negotiated, neg_bits,
               adv_phase});
  endproperty
  // A run is done only after PARAM, and PARAM negotiates once, so what it
  // settled holds for the rest of the run
  property p_done_neg;
    done |-> negotiated;
  endproperty
  property p_neg_held;
    (start || done) && $past(start && negotiated) |->
      negotiated && $stable(neg_bits) && $stable(by8);
  endproperty
  // PARAM runs once per reset, so the x8 mode holds even once the LTSM has
  // stopped the run, while the reader may still decode with it
  property p_x8_kept;
    $past(negotiated) |-> negotiated && $stable(by8);
  endproperty
  // It is done with no engine started and no requester test open, so nothing of
  // MBINIT is left on the sideband. A requester's test runs from the cycle
  // after its start to its done.
  logic req_busy;
  always_ff @(posedge clk or posedge rst)
    if (rst) req_busy <= 1'b0;
    else if (req_busy) req_busy <= !d2c_req_done;
    else if (d2c_req_start) req_busy <= 1'b1;
  property p_engines_idle;
    done |-> !d2c_req_start && !req_busy && !d2c_rsp_start;
  endproperty
  // It touches the pattern and D2C engines only after PARAM, as REPAIRCLK is
  // the first sub-state to send a pattern. By then the x8 mode the reader
  // decodes with is settled.
  property p_neg_first;
    using_writer || using_reader || d2c_req_start || d2c_rsp_start |->
      $past(negotiated);
  endproperty
  // REPAIRCLK sends the clock repair pattern every run, so it is done only
  // after a request of its own was taken by the writer
  logic pw_used;
  always_ff @(posedge clk or posedge rst)
    if (rst) pw_used <= 1'b0;
    else if (pw_fire) pw_used <= 1'b1;
  property p_done_wrote;
    done |-> pw_used;
  endproperty
  // It applies no width while the pattern reader may have a window open for it,
  // in its own test or in the remote's test on the responder, since the reader
  // decodes the lanes with that width
  property p_width_quiet;
    width_valid |-> !using_reader && !d2c_rsp_start;
  endproperty
  // It uses the pattern writer and reader itself only before its first
  // engine start, in REPAIRCLK, REPAIRVAL and REVERSALMB, and not once done
  logic eng_seen;
  always_ff @(posedge clk or posedge rst)
    if (rst) eng_seen <= 1'b0;
    else if (d2c_req_start || d2c_rsp_start) eng_seen <= 1'b1;
  property p_own_pattern;
    using_writer || using_reader |->
      !eng_seen && !d2c_req_start && !d2c_rsp_start && !done;
  endproperty
  // The LTSM resets it asynchronously, so it lets both go at once in reset
  property p_reset_free;
    disable iff (1'b0) rst |-> !using_writer && !using_reader;
  endproperty
  // done never comes with an error, and in a run an error never while paused
  property p_error_done;
    done |-> !error;
  endproperty
  property p_error_paused;
    start && error |-> !paused;
  endproperty
  // No interoperable settings fails a run
  property p_interop;
    interop_fail && start |-> error;
  endproperty
  // An apply in a run writes a width of the package, after PARAM, or 000b when
  // no degrade is possible. The Lane maps take no other code.
  function automatic logic pkg_code(logic [2:0] code);
    return by8 ? code inside {3'b011, 3'b100, 3'b101}
               : code inside {3'b001, 3'b010, 3'b011};
  endfunction
  property p_width_code;
    start && width_valid |-> negotiated &&
      (pkg_code(tx_code) || tx_code == '0) &&
      (pkg_code(rx_code) || rx_code == '0);
  endproperty
  // A 000b width is never handed over, as it fails the run, and once done
  // nothing more is applied
  logic none_l;
  always_ff @(posedge clk or posedge rst)
    if (rst) none_l <= 1'b0;
    else if (start && width_valid && (tx_code == '0 || rx_code == '0))
      none_l <= 1'b1;
  property p_none_kept;
    done |-> !none_l && !width_valid;
  endproperty

  // The last apply gives both Lane maps one width, which LogicalPhy checks in
  // Active. REPAIRMB applies at least once in every run that ends done. A run
  // the LTSM stopped is not checked, since it has left for TRAINERROR.
  function automatic logic [4:0] width_of(logic [2:0] code);
    case (code)
      3'b011: return by8 ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction
  logic applied, cut;
  logic [2:0] last_tx, last_rx;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      applied <= 1'b0;
      cut <= 1'b0;
      last_tx <= '0;
      last_rx <= '0;
    end else begin
      if (ran && !start && !done) cut <= 1'b1;
      if (width_valid) begin
        applied <= 1'b1;
        last_tx <= tx_code;
        last_rx <= rx_code;
      end
    end
  property p_width_match;
    done && !cut |-> applied && width_of(last_tx) == width_of(last_rx);
  endproperty
  // It claims only a packet offered, only an MBINIT message, and in only
  // one half, so no other LTSM client is handed the same packet
  property p_claim;
    req_rx_ready || rsp_rx_ready |->
      sb_rx_valid && sb_rx_data[21:14] inside {8'hA5, 8'hAA} &&
      !(req_rx_ready && rsp_rx_ready);
  endproperty
  // The common rate is no more than ours
  property p_neg_rate;
    negotiated |-> neg_rate <= loc_rate;
  endproperty

  // The LTSM restarts its 8 ms timer on each step or Stall, so a step must come
  // with every sub-state move, give or take a cycle. Then each sub-state times
  // out on its own.
  logic [2:0] state_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) state_q <= '0;
    else state_q <= state;
  logic moved;
  assign moved = state != state_q;
  property p_step_moves;
    start && step |-> ##[0:1] moved;
  endproperty
  property p_move_steps;
    start && moved |-> step || $past(step);
  endproperty
  // Our SFES is off, so there is no SBFE exchange and PARAM never stalls
  property p_no_stall;
    !stall;
  endproperty
  // Its sub-state sits at PARAM until started, and steps through MBINIT in
  // order
  logic [2:0] state_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) state_q <= '0;
    else state_q <= state;
  property p_state_idle;
    !ran |-> state == '0;
  endproperty
  property p_state_arc;
    state == state_q || state_q < 3'd6 && state == state_q + 3'd1;
  endproperty

  // A defined sub-state, PARAM to REPAIRMB, at any time
  property p_state_legal;
    disable iff (1'b0) state <= 3'd6;
  endproperty
  // Its reset is asynchronous, so while held it reports nothing
  property p_reset_idle;
    disable iff (1'b0) rst |->
      state == '0 && !done && !error && !step && !stall && !paused &&
      !interop_fail && !reversal && !width_valid && !negotiated &&
      !d2c_req_start && !d2c_rsp_start;
  endproperty

  if (MBINIT_IS_DUT) begin : g_mbinit
    assert_mil_state_legal: assert property (p_state_legal);
    assert_mil_reset_idle: assert property (p_reset_idle);
    assert_mil_state_idle: assert property (p_state_idle);
    assert_mil_state_arc: assert property (p_state_arc);
    assert_mil_done: assert property (p_done);
    assert_mil_quiet: assert property (p_quiet);
    assert_mil_held: assert property (p_held);
    assert_mil_neg_held: assert property (p_neg_held);
    assert_mil_done_neg: assert property (p_done_neg);
    assert_mil_engines_idle: assert property (p_engines_idle);
    assert_mil_own_pattern: assert property (p_own_pattern);
    assert_mil_reset_free: assert property (p_reset_free);
    assert_mil_width_quiet: assert property (p_width_quiet);
    assert_mil_neg_first: assert property (p_neg_first);
    assert_mil_x8_kept: assert property (p_x8_kept);
    assert_mil_done_wrote: assert property (p_done_wrote);
    assert_mil_error_done: assert property (p_error_done);
    assert_mil_error_paused: assert property (p_error_paused);
    assert_mil_interop: assert property (p_interop);
    assert_mil_width_code: assert property (p_width_code);
    assert_mil_none_kept: assert property (p_none_kept);
    assert_mil_neg_rate: assert property (p_neg_rate);
    assert_mil_step_moves: assert property (p_step_moves);
    assert_mil_move_steps: assert property (p_move_steps);
    assert_mil_no_stall: assert property (p_no_stall);
    assert_mil_width_match: assert property (p_width_match);
    assert_mil_claim: assert property (p_claim);
    cover_mil_step: cover property (start && step ##1 start && step [->1]);
  end else begin : g_ltsm
    assume_mil_state_legal: assume property (p_state_legal);
    assume_mil_reset_idle: assume property (p_reset_idle);
    assume_mil_state_idle: assume property (p_state_idle);
    assume_mil_state_arc: assume property (p_state_arc);
    assume_mil_done: assume property (p_done);
    assume_mil_quiet: assume property (p_quiet);
    assume_mil_held: assume property (p_held);
    assume_mil_neg_held: assume property (p_neg_held);
    assume_mil_done_neg: assume property (p_done_neg);
    assume_mil_engines_idle: assume property (p_engines_idle);
    assume_mil_own_pattern: assume property (p_own_pattern);
    assume_mil_reset_free: assume property (p_reset_free);
    assume_mil_width_quiet: assume property (p_width_quiet);
    assume_mil_neg_first: assume property (p_neg_first);
    assume_mil_x8_kept: assume property (p_x8_kept);
    assume_mil_done_wrote: assume property (p_done_wrote);
    assume_mil_error_done: assume property (p_error_done);
    assume_mil_error_paused: assume property (p_error_paused);
    assume_mil_interop: assume property (p_interop);
    assume_mil_width_code: assume property (p_width_code);
    assume_mil_none_kept: assume property (p_none_kept);
    assume_mil_neg_rate: assume property (p_neg_rate);
    assume_mil_step_moves: assume property (p_step_moves);
    assume_mil_move_steps: assume property (p_move_steps);
    assume_mil_no_stall: assume property (p_no_stall);
    assume_mil_width_match: assume property (p_width_match);
    assume_mil_claim: assume property (p_claim);
  end

endmodule
