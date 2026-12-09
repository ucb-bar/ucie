// Which sideband packets a Data to Clock engine takes. The LTSM offers every
// packet to every client, so each packet must have exactly one taker. An engine
// takes only messages the remote sends in a test of its own kind. A requester
// takes them from its start to its done. A responder takes a start req while
// started, then the rest of that test up to its done. d2c_engines asserts this
// and link_training_sm assumes it. rst is the engine's own reset.

module D2CClaim_props #(
  parameter bit ENGINE_IS_DUT = 1'b1,
  // 0 Tx point test, 1 Tx eye sweep, 2 Rx point test, 3 Rx eye sweep
  parameter int TEST = 0,
  parameter bit REQUESTER = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,
  input logic rx_valid,
  input logic [127:0] rx_data,
  input logic rx_ready
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam bit TX_TEST = TEST < 2;
  localparam bit TX_SIDE = TX_TEST == REQUESTER;
  localparam logic [7:0] REQ = 8'h85, RESP = 8'h8A, DONE_MSG = 8'h81;
  localparam logic [7:0] SUB_START =
    TEST == 0 ? 8'h01 : TEST == 1 ? 8'h05 : TEST == 2 ? 8'h07 : 8'h0A;
  localparam logic [7:0] SUB_STOP =
    TX_TEST ? 8'h03 : TEST == 2 ? 8'h08 : 8'h0B;
  localparam logic [7:0] SUB_END =
    TEST == 0 ? 8'h04 : TEST == 1 ? 8'h06 : TEST == 2 ? 8'h09 : 8'h0D;
  localparam logic [7:0] SUB_CLEAR = 8'h02, SUB_SWEEP_DONE = 8'h0C;

  function automatic logic is(logic [127:0] w, logic [7:0] c, logic [7:0] s);
    return w[21:14] == c && w[39:32] == s;
  endfunction

  // A message the remote sends in a test of this kind, as D2CSeq_props
  // orders them
  function automatic logic theirs(logic [127:0] w);
    logic init, txs;
    init = !REQUESTER;
    txs = !TX_SIDE;
    return init && is(w, REQ, SUB_START) ||
           !init && is(w, RESP, SUB_START) ||
           txs && is(w, REQ, SUB_CLEAR) ||
           !txs && is(w, RESP, SUB_CLEAR) ||
           txs && is(w, REQ, SUB_STOP) ||
           !txs && is(w, RESP, SUB_STOP) ||
           txs && TEST == 1 && is(w, REQ, SUB_END) ||
           txs && TEST == 3 && is(w, DONE_MSG, SUB_SWEEP_DONE) ||
           init && is(w, REQ, SUB_END) ||
           !init && is(w, RESP, SUB_END);
  endfunction

  // The test in progress. A requester's runs from its start to its done.
  // A responder's opens on the start req it takes and closes on its done.
  logic open;
  always_ff @(posedge clk or posedge rst)
    if (rst) open <= 1'b0;
    else if (open) open <= !done;
    else if (REQUESTER) open <= start;
    else open <= rx_valid && rx_ready && is(rx_data, REQ, SUB_START);

  property p_claim_kind;
    rx_ready |-> rx_valid && theirs(rx_data);
  endproperty
  property p_claim_when;
    rx_ready |-> open || start && (REQUESTER || is(rx_data, REQ, SUB_START));
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_dc_claim_kind: assert property (p_claim_kind);
    assert_dc_claim_when: assert property (p_claim_when);
  end else begin : g_ltsm
    assume_dc_claim_kind: assume property (p_claim_kind);
    assume_dc_claim_when: assume property (p_claim_when);
  end

endmodule
