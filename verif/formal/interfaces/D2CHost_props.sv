// The start and done handshake between a training state machine, the host, and
// one Data to Clock engine. A start begins a test, which runs until done. A
// requester's host keeps the test and pattern steady from the start on. A
// responder's tests are driven by the remote and its host holds start for a
// whole substate, so the host only promises that the pattern holds while start
// is up. The engine answers only during a test and gives any results by done.
// d2c_engines asserts the engine side and assumes the host side, and mbinit and
// mbtrain do the opposite. The remote finishing its last test before the
// substate ends is left to the two-die run.

module D2CHost_props #(
  parameter bit HOST_IS_DUT = 1'b1,
  parameter bit HAS_RESULTS = 1'b0,
  // The results are a pulse before done, not a level held up to it
  parameter bit RES_BEFORE = 1'b0,
  // A responder, whose test the remote runs
  parameter bit RESPONDER = 1'b0
) (
  input logic clk,
  input logic rst,
  // The host's controller gave training up, so neither side promises anything
  // until reset
  input logic stop,
  input logic start,
  input logic [1:0] pattern,
  input logic done,
  input logic res_valid
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst || stop);

  // A test runs from the cycle after its start up to its done. seen marks
  // results given in it.
  logic busy, seen;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      busy <= 1'b0;
      seen <= 1'b0;
    end else if (busy) begin
      if (done) begin
        busy <= 1'b0;
        seen <= 1'b0;
      end else if (res_valid) seen <= 1'b1;
    end else if (start) busy <= 1'b1;

  // A start comes only between tests, or held from the one that began the
  // test. The pattern holds while start does.
  property p_start;
    $rose(start) |-> !busy;
  endproperty
  property p_pattern_hold;
    start |-> !$past(start) || $stable(pattern);
  endproperty
  // A test sends VALTRAIN, Per Lane ID or LFSR. Only MBINIT.REPAIRCLK sends the
  // clock repair pattern, and on its own.
  property p_pattern_kind;
    start |-> pattern != 2'd0;
  endproperty
  // The engine is done only in a test
  property p_done;
    done |-> busy;
  endproperty
  // Results come in a test, by done, and done comes with them or after
  property p_results;
    res_valid |-> busy && !(RES_BEFORE && done);
  endproperty
  property p_done_after;
    done |-> seen || !RES_BEFORE && res_valid;
  endproperty

  if (HOST_IS_DUT) begin : g_host
    if (!RESPONDER) begin : g_req
      assert_dh_start: assert property (p_start);
    end
    assert_dh_pattern_hold: assert property (p_pattern_hold);
    assert_dh_pattern_kind: assert property (p_pattern_kind);
    assume_dh_done: assume property (p_done);
    if (HAS_RESULTS) begin : g_res
      assume_dh_results: assume property (p_results);
      assume_dh_done_after: assume property (p_done_after);
    end
  end else begin : g_engine
    if (!RESPONDER) begin : g_req
      assume_dh_start: assume property (p_start);
    end
    assume_dh_pattern_hold: assume property (p_pattern_hold);
    assume_dh_pattern_kind: assume property (p_pattern_kind);
    assert_dh_done: assert property (p_done);
    if (HAS_RESULTS) begin : g_res
      assert_dh_results: assert property (p_results);
      assert_dh_done_after: assert property (p_done_after);
    end
  end

endmodule
