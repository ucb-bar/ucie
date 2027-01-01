// Pattern reader client holds its claim from its request until it takes the
// response, as the LTSM routes the reader only to the claiming client. The
// responder of the Tx point test may also abandon the window, by raising done
// and dropping it. The crossing takes the settings of the request as it is
// raised and is ready some cycles later, so they are stable while the request
// waits. `done` ends a window and requests its result, so it is low while no
// window is open. mbinit and d2c_engines assert this for all five
// clients, and link_training_sm assumes it.

module pattern_reader_client_props #(
  parameter bit CLIENT_IS_DUT = 1'b1,

  // May abandon its window, as its remote may leave a test unfinished
  parameter bit MAY_ABANDON_TEST = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic using_reader,
  input logic req_valid,
  input logic req_ready,

  // Every setting of the request, packed
  input logic [55:0] req_bits,
  input logic done,
  input logic resp_valid,
  input logic resp_ready
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // From the accepted request up to the accepted response
  logic window_open, done_seen, window_abandoned;
  assign window_abandoned = MAY_ABANDON_TEST && done_seen && !done;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {window_open, done_seen} <= '0;
    else if (req_valid && req_ready) {window_open, done_seen} <= 2'b10;
    else if (resp_valid && resp_ready || window_abandoned) begin
      {window_open, done_seen} <= '0;
    end else if (window_open && done) done_seen <= 1'b1;
  end

  property p_claim_held_until_resp;
    req_valid || window_open && !window_abandoned |-> using_reader;
  endproperty

  // A client requests one window at a time
  property p_one_window_at_a_time;
    window_open && !window_abandoned |-> !req_valid;
  endproperty
  property p_req_bits_stable;
    req_valid && !req_ready ##1 req_valid |-> $stable(req_bits);
  endproperty

  // done ends a window, so it rises only in an open window. It stays high until
  // the response is taken, as dropping it abandons the window.
  property p_done_only_in_open_window;
    done |-> window_open;
  endproperty
  property p_done_held_until_resp;
    window_open && done && !(resp_valid && resp_ready) |=> done;
  endproperty

  if (CLIENT_IS_DUT) begin : g_client
    assert_pattern_reader_client_claim_held_until_resp: assert property (
        p_claim_held_until_resp
    );

    assert_pattern_reader_client_one_window_at_a_time: assert property (
        p_one_window_at_a_time
    );

    assert_pattern_reader_client_req_bits_stable: assert property (
        p_req_bits_stable
    );

    assert_pattern_reader_client_done_only_in_open_window: assert property (
        p_done_only_in_open_window
    );
    if (!MAY_ABANDON_TEST) begin : g_keeps
      assert_pattern_reader_client_done_held_until_resp: assert property (
          p_done_held_until_resp
      );
    end
  end else begin : g_ltsm
    assume_pattern_reader_client_claim_held_until_resp: assume property (
        p_claim_held_until_resp
    );

    assume_pattern_reader_client_one_window_at_a_time: assume property (
        p_one_window_at_a_time
    );

    assume_pattern_reader_client_req_bits_stable: assume property (
        p_req_bits_stable
    );

    assume_pattern_reader_client_done_only_in_open_window: assume property (
        p_done_only_in_open_window
    );
    if (!MAY_ABANDON_TEST) begin : g_keeps
      assume_pattern_reader_client_done_held_until_resp: assume property (
          p_done_held_until_resp
      );
    end
  end

endmodule
