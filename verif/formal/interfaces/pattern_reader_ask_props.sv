// Rules for when a pattern reader client may request a window. The remote's
// LFSR clear or MBINIT init req requests this side to prepare for its pattern,
// and the remote sends the pattern only after the resp. So a client takes at
// most one window for each such req, after the req arrives, and each resp
// answers one req, with a window open by then. A request that a client drops
// while it waits for the reader is not raised again for the same req, so the
// remote always has a message to send between two requests. This also holds in
// a client that the LTSM has abandoned, as it still receives packets until the
// LTSM leaves its state. A client may abandon its test when the remote has left
// it, and then owes nothing. mbinit, mbtrain and d2c_engines assert this for
// every module that shares the sideband, and link_training_sm assumes it to
// prove how far apart windows are. A module without a reader never sends such a
// resp.

module pattern_reader_ask_props #(
  parameter bit CLIENT_IS_DUT = 1'b1,
  parameter bit HAS_READER = 1'b1,

  // May abandon its test, indicated by test_abandoned
  parameter bit MAY_ABANDON_TEST = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic rx_valid,
  input logic rx_ready,
  input logic [127:0] rx_data,
  input logic tx_valid,
  input logic tx_ready,
  input logic [127:0] tx_data,
  input logic req_valid,
  input logic req_accepted,
  input logic req_done,
  input logic let_go
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // LFSR clear of a Data to Clock test, and in MBINIT the REPAIRCLK,
  // REPAIRVAL and REVERSALMB init and the REVERSALMB clear error
  function automatic logic is_window_message(logic [127:0] packet, logic resp);
    return packet[21:14] == (resp ? 8'h8A : 8'h85) && packet[39:32] == 8'h02 ||
           packet[21:14] == (resp ? 8'hAA : 8'hA5) &&
             packet[39:32] inside {8'h03, 8'h09, 8'h0D, 8'h0E};
  endfunction

  // Req whose resp has not been sent, whether a window was requested and
  // whether the req has had one. A window is open until done, and a window that
  // is still waiting to open is not open.
  logic remote_req_accepted, resp_pending, window_granted, window_requested,
      valid_q, req_raised, window_open;
  assign req_raised = req_valid && !valid_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      window_requested <= 1'b0;
      valid_q <= 1'b0;
      window_open <= 1'b0;
    end else begin
      valid_q <= req_valid && !req_accepted;
      window_open <= req_accepted || window_open && !req_done && !req_valid;
      window_requested <= !let_go && (req_raised ||
          window_requested && !remote_req_accepted);
    end
  end
  assign remote_req_accepted = rx_valid && rx_ready &&
      is_window_message(rx_data, 1'b0);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      resp_pending <= 1'b0;
      window_granted <= 1'b0;
    end else if (let_go) begin
      resp_pending <= 1'b0;
      window_granted <= 1'b0;
    end else begin
      if (tx_valid && tx_ready && is_window_message(tx_data, 1'b1)) begin
        resp_pending <= 1'b0;
      end
      if (req_accepted) window_granted <= 1'b1;
      if (remote_req_accepted) begin
        resp_pending <= 1'b1;
        window_granted <= req_accepted;
      end
    end
  end

  property p_only_after_remote_req;
    req_accepted |-> remote_req_accepted || resp_pending && !window_granted;
  endproperty
  property p_requested_once_per_remote_req;
    req_raised |-> remote_req_accepted || resp_pending && !window_requested;
  endproperty
  property p_open_before_resp;
    tx_valid && is_window_message(tx_data, 1'b1) |-> resp_pending &&
      (req_accepted || window_open && !req_valid);
  endproperty

  // Client that abandoned its test requests nothing
  property p_not_requested_after_test_abandoned;
    !(let_go && req_valid);
  endproperty

  // Remote sends one such req at a time and waits for the resp
  property p_one_remote_req_pending;
    rx_valid && is_window_message(rx_data, 1'b0) |-> !resp_pending;
  endproperty
  property p_no_resp_without_reader;
    !(tx_valid && is_window_message(tx_data, 1'b1));
  endproperty

  if (CLIENT_IS_DUT && HAS_READER) begin : g_client
    assert_pattern_window_only_after_remote_req: assert property (
        p_only_after_remote_req
    );

    assert_pattern_window_requested_once_per_remote_req: assert property (
        p_requested_once_per_remote_req
    );

    assert_pattern_window_open_before_resp: assert property (
        p_open_before_resp
    );

    assume_pattern_window_one_remote_req_pending: assume property (
        p_one_remote_req_pending
    );
    if (MAY_ABANDON_TEST) begin : g_go
      assert_pattern_window_not_requested_after_test_abandoned: assert property
          (
              p_not_requested_after_test_abandoned
          );
    end
  end else if (CLIENT_IS_DUT) begin : g_other
    assert_pattern_window_no_resp_without_reader: assert property (
        p_no_resp_without_reader
    );
  end else if (HAS_READER) begin : g_ltsm
    assume_pattern_window_only_after_remote_req: assume property (
        p_only_after_remote_req
    );

    assume_pattern_window_requested_once_per_remote_req: assume property (
        p_requested_once_per_remote_req
    );

    assume_pattern_window_open_before_resp: assume property (
        p_open_before_resp
    );

    assert_pattern_window_one_remote_req_pending: assert property (
        p_one_remote_req_pending
    );
    if (MAY_ABANDON_TEST) begin : g_go
      assume_pattern_window_not_requested_after_test_abandoned: assume property
          (
              p_not_requested_after_test_abandoned
          );
    end
  end else begin : g_ltsm_other
    assume_pattern_window_no_resp_without_reader: assume property (
        p_no_resp_without_reader
    );
  end

endmodule
