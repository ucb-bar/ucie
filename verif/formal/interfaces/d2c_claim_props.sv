// Rules for which sideband packets a Data to Clock engine takes. The LTSM
// offers every packet to every client, so exactly one must take it. An engine
// takes only the remote's messages of its own kind of test. A requester takes
// them from its start to its done. A responder takes a start req while started,
// then the rest of that test up to its done. d2c_engines asserts this and
// link_training_sm assumes it. `rst` is the reset of the engine.

module d2c_claim_props #(
  parameter bit ENGINE_IS_DUT = 1'b1,

  // 0 Tx point test, 1 Tx eye sweep, 2 Rx point test, 3 Rx eye sweep
  parameter int TEST = 0,
  parameter bit IS_REQUESTER = 1'b1,

  // Dropping start ends a responder's test, as the remote may leave it
  // unfinished
  parameter bit MAY_ABANDON_TEST = 1'b0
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

  localparam bit IS_TX_TEST = TEST < 2;
  localparam bit IS_TX_SIDE = IS_TX_TEST == IS_REQUESTER;
  localparam logic [7:0] REQ = 8'h85, RESP = 8'h8A, DONE_MSG = 8'h81;
  localparam logic [7:0] SUBCODE_START =
    TEST == 0 ? 8'h01 : TEST == 1 ? 8'h05 : TEST == 2 ? 8'h07 : 8'h0A;
  localparam logic [7:0] SUBCODE_STOP =
    IS_TX_TEST ? 8'h03 : TEST == 2 ? 8'h08 : 8'h0B;
  localparam logic [7:0] SUBCODE_END =
    TEST == 0 ? 8'h04 : TEST == 1 ? 8'h06 : TEST == 2 ? 8'h09 : 8'h0D;
  localparam logic [7:0] SUBCODE_CLEAR = 8'h02, SUBCODE_SWEEP_DONE = 8'h0C;

  function automatic logic is_message(
      logic [127:0] d2c_message, logic [7:0] msgcode, logic [7:0] subcode);
    return d2c_message[21:14] == msgcode && d2c_message[39:32] == subcode;
  endfunction

  // Message the remote sends in a test of this kind, as d2c_seq_props
  // orders them
  function automatic logic is_remote_message(logic [127:0] d2c_message);
    logic sent_by_requester, sent_by_tx_side;
    sent_by_requester = !IS_REQUESTER;
    sent_by_tx_side = !IS_TX_SIDE;
    return sent_by_requester && is_message(d2c_message, REQ, SUBCODE_START) ||
           !sent_by_requester && is_message(d2c_message, RESP, SUBCODE_START) ||
           sent_by_tx_side && is_message(d2c_message, REQ, SUBCODE_CLEAR) ||
           !sent_by_tx_side && is_message(d2c_message, RESP, SUBCODE_CLEAR) ||
           sent_by_tx_side && is_message(d2c_message, REQ, SUBCODE_STOP) ||
           !sent_by_tx_side && is_message(d2c_message, RESP, SUBCODE_STOP) ||
           sent_by_tx_side && TEST == 1 &&
               is_message(d2c_message, REQ, SUBCODE_END) ||
           sent_by_tx_side && TEST == 3 &&
               is_message(d2c_message, DONE_MSG, SUBCODE_SWEEP_DONE) ||
           sent_by_requester && is_message(d2c_message, REQ, SUBCODE_END) ||
           !sent_by_requester && is_message(d2c_message, RESP, SUBCODE_END);
  endfunction

  // Test in progress. A requester's test runs from its start to its done. A
  // responder's test opens on the start req that it takes and closes on its
  // done.
  logic test_in_progress;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) test_in_progress <= 1'b0;
    else if (MAY_ABANDON_TEST && !start) test_in_progress <= 1'b0;
    else if (test_in_progress) test_in_progress <= !done;
    else if (IS_REQUESTER) begin
      test_in_progress <= start;
    end else begin
      test_in_progress <= rx_valid && rx_ready &&
          is_message(rx_data, REQ, SUBCODE_START);
    end
  end

  property p_own_test_messages;
    rx_ready |-> rx_valid && is_remote_message(rx_data);
  endproperty
  property p_during_test;
    rx_ready |-> (start || !MAY_ABANDON_TEST) &&
      (test_in_progress || start && (IS_REQUESTER ||
          is_message(rx_data, REQ, SUBCODE_START)));
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_d2c_claim_only_own_test_messages: assert property (
        p_own_test_messages
    );

    assert_d2c_claim_only_during_test: assert property (p_during_test);
  end else begin : g_ltsm
    assume_d2c_claim_only_own_test_messages: assume property (
        p_own_test_messages
    );

    assume_d2c_claim_only_during_test: assume property (p_during_test);
  end

endmodule
