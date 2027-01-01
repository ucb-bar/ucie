// Receive handshake on FDI and the data that it enables. The data has its
// own clock, which is the same clock where FDI has a single one. When the
// Protocol Layer is the DUT its rules are asserted and the Adapter's are
// assumed, and vice versa.

module fdi_receive_props
  import spec_fdi_pkg::*;
#(
  parameter bit PROTOCOL_IS_DUT = 1'b1,
  parameter int N_BYTES = 64,
  parameter bit ONE_CLOCK = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic rx_clk,
  input logic rx_rst,
  input logic [3:0] pl_state_sts,
  input logic pl_rx_active_req,
  input logic lp_rx_active_sts,
  input logic pl_valid,
  input logic [8*N_BYTES-1:0] pl_data,
  input logic [7:0] pl_stream,
  input logic pl_error
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules skip
  // the cycle after it, which the reset rules check
  logic rst_q, rx_rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // Just out of reset, which may end before the clock has ticked. With
  // free-running clocks nothing is known before the first edge, so only the end
  // of a reset is checked there.
  wire from_rst = rst_q && !rst || ONE_CLOCK && $past(rst);
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) rx_rst_q <= 1'b1;
    else rx_rst_q <= 1'b0;
  end
  wire from_rx_rst = rx_rst_q && !rx_rst ||
    ONE_CLOCK && $past(rx_rst, 1, 1'b1, @(posedge rx_clk));
  default disable iff (rst || rst_q);

  //////////////////////////
  // Protocol Layer rules //
  //////////////////////////
  property p_active_sts_low_in_reset; from_rst |->
      !lp_rx_active_sts; endproperty

  // Flop separates the request from its answer, so no loop can form
  property p_active_sts_rises_after_req;
    $rose(lp_rx_active_sts) |-> $past(pl_rx_active_req);
  endproperty

  // Answer is to a request that has dropped, and the request may already be
  // high again
  property p_active_sts_falls_after_req_falls;
    $fell(lp_rx_active_sts) |-> !pl_rx_active_req || !$past(pl_rx_active_req);
  endproperty

  // The same as seen on rx_clk, which may tick before clk does again
  logic was_receiver_open;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was_receiver_open <= 1'b0;
    else was_receiver_open <= pl_rx_active_req && lp_rx_active_sts;
  end
  property p_sts_holds;
    was_receiver_open && pl_rx_active_req |-> lp_rx_active_sts;
  endproperty
  property p_active_sts_asserted_eventually;
    pl_rx_active_req |-> s_eventually lp_rx_active_sts;
  endproperty
  property p_active_sts_deasserted_eventually;
    !pl_rx_active_req |-> s_eventually !lp_rx_active_sts;
  endproperty

  ///////////////////
  // Adapter rules //
  ///////////////////
  property p_active_req_low_in_reset; from_rst |->
      !pl_rx_active_req; endproperty
  property p_active_req_rises_in_allowed_state;
    $rose(pl_rx_active_req) |-> !lp_rx_active_sts &&
      (is_active(pl_state_sts) ||
       pl_state_sts inside {STS_RESET, STS_RETRAIN});
  endproperty

  // Assumptions also rely on the answer of the previous cycle. Otherwise an
  // answer in the same cycle as the request would stop the request, and no
  // check would notice.
  property p_req_rise_seen;
    $rose(pl_rx_active_req) |->
      (!lp_rx_active_sts || !$past(lp_rx_active_sts)) &&
      (is_active(pl_state_sts) ||
       pl_state_sts inside {STS_RESET, STS_RETRAIN});
  endproperty

  // Answer may fall in the same cycle as the request
  property p_active_req_falls_after_sts;
    $fell(pl_rx_active_req) |-> lp_rx_active_sts || $past(lp_rx_active_sts);
  endproperty

  // Receiver is closed before Active or LinkError ends. Only the entry into
  // LinkError does not wait for it.
  property p_closed_before_state_exit;
    is_active($past(pl_state_sts)) && !is_active(pl_state_sts) &&
      pl_state_sts != STS_LINKERROR ||
    $past(pl_state_sts) == STS_LINKERROR && pl_state_sts != STS_LINKERROR |->
      $past(!pl_rx_active_req && !lp_rx_active_sts);
  endproperty

  // State that drops data closes the receiver, which opens again only after
  // that state. LinkReset and Disabled are entered with the receiver closed,
  // whatever state FDI was in, as it may be open in Reset and Retrain too.
  // LinkError ends with it closed.
  wire receiver_closed = !pl_rx_active_req && !lp_rx_active_sts;
  wire in_down_state = drops_data(pl_state_sts);
  property p_closed_before_down_state;
    pl_state_sts != $past(pl_state_sts) &&
      pl_state_sts inside {STS_LINKRESET, STS_DISABLED} ||
    $past(in_down_state) && !in_down_state |-> $past(receiver_closed);
  endproperty
  property p_closed_eventually_in_down_state;
    in_down_state |-> s_eventually receiver_closed;
  endproperty

  property p_data_reset;
    from_rx_rst |-> !pl_valid && !pl_error && pl_data == '0;
  endproperty
  property p_stream; pl_valid |-> pl_stream == STREAM_ID; endproperty
  // Out of reset, only a stream ID that is tied to its value may be nonzero
  property p_stream_reset;
    from_rx_rst |-> pl_stream inside {'0, STREAM_ID};
  endproperty
  logic is_stream_id_tied;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) is_stream_id_tied <= 1'b0;
    else if (rx_rst_q) is_stream_id_tied <= pl_stream == STREAM_ID;
  end
  property p_stream_tied; is_stream_id_tied |->
      pl_stream == STREAM_ID; endproperty
  property p_data_open;
    pl_valid || pl_error |-> pl_rx_active_req && lp_rx_active_sts;
  endproperty

  if (PROTOCOL_IS_DUT) begin : g_protocol
    assert_fdi_receive_active_sts_low_in_reset: assert property (
        disable iff (1'b0) p_active_sts_low_in_reset
    );

    assert_fdi_receive_active_sts_rises_after_req: assert property (
        p_active_sts_rises_after_req
    );

    assert_fdi_receive_active_sts_falls_after_req_falls: assert property (
        p_active_sts_falls_after_req_falls
    );

    assert_fdi_receive_active_sts_held_while_requested: assert property (
        @(posedge rx_clk) disable iff (rst) p_sts_holds
    );

    assert_fdi_receive_active_sts_asserted_eventually: assert property (
        p_active_sts_asserted_eventually
    );

    assert_fdi_receive_active_sts_deasserted_eventually: assert property (
        p_active_sts_deasserted_eventually
    );

    assume_fdi_receive_active_req_low_in_reset: assume property (
        disable iff (1'b0) p_active_req_low_in_reset
    );

    assume_fdi_receive_active_req_rises_in_allowed_state: assume property (
        p_req_rise_seen
    );

    assume_fdi_receive_active_req_falls_after_sts: assume property (
        p_active_req_falls_after_sts
    );

    assume_fdi_receive_closed_before_state_exit: assume property (
        p_closed_before_state_exit
    );

    assume_fdi_receive_data_low_in_reset: assume property (
        @(posedge rx_clk) disable iff (1'b0) p_data_reset
    );

    assume_fdi_receive_stream_id: assume property (
        @(posedge rx_clk) disable iff (rx_rst || rx_rst_q) p_stream
    );

    assume_fdi_receive_stream_id_in_reset: assume property (
        @(posedge rx_clk) disable iff (1'b0) p_stream_reset
    );

    assume_fdi_receive_tied_stream_id_stable: assume property (
        @(posedge rx_clk) disable iff (rx_rst || rx_rst_q) p_stream_tied
    );
  end else begin : g_adapter
    assume_fdi_receive_active_sts_low_in_reset: assume property (
        disable iff (1'b0) p_active_sts_low_in_reset
    );

    assume_fdi_receive_active_sts_rises_after_req: assume property (
        p_active_sts_rises_after_req
    );

    assume_fdi_receive_active_sts_falls_after_req_falls: assume property (
        p_active_sts_falls_after_req_falls
    );

    assume_fdi_receive_active_sts_held_while_requested: assume property (
        @(posedge rx_clk) disable iff (rst) p_sts_holds
    );

    assume_fdi_receive_active_sts_asserted_eventually: assume property (
        p_active_sts_asserted_eventually
    );

    assume_fdi_receive_active_sts_deasserted_eventually: assume property (
        p_active_sts_deasserted_eventually
    );

    assert_fdi_receive_active_req_low_in_reset: assert property (
        disable iff (1'b0) p_active_req_low_in_reset
    );

    assert_fdi_receive_active_req_rises_in_allowed_state: assert property (
        p_active_req_rises_in_allowed_state
    );

    assert_fdi_receive_active_req_falls_after_sts: assert property (
        p_active_req_falls_after_sts
    );

    assert_fdi_receive_closed_before_state_exit: assert property (
        p_closed_before_state_exit
    );

    assert_fdi_receive_closed_before_down_state: assert property (
        p_closed_before_down_state
    );

    assert_fdi_receive_closed_eventually_in_down_state: assert property (
        p_closed_eventually_in_down_state
    );

    assert_fdi_receive_data_low_in_reset: assert property (
        @(posedge rx_clk) disable iff (1'b0) p_data_reset
    );

    assert_fdi_receive_stream_id: assert property (
        @(posedge rx_clk) disable iff (rx_rst || rx_rst_q) p_stream
    );

    assert_fdi_receive_stream_id_in_reset: assert property (
        @(posedge rx_clk) disable iff (1'b0) p_stream_reset
    );

    assert_fdi_receive_tied_stream_id_stable: assert property (
        @(posedge rx_clk) disable iff (rx_rst || rx_rst_q) p_stream_tied
    );

    assert_fdi_receive_data_only_while_open: assert property (
        @(posedge rx_clk) disable iff (rx_rst || rx_rst_q) p_data_open
    );
  end

  cover_fdi_receive_handshake: cover property ($fell(lp_rx_active_sts));

  cover_fdi_receive_second_handshake: cover property (
      $fell(lp_rx_active_sts) ##[1:$] $rose(lp_rx_active_sts)
  );

  // Receiver closes and opens again while the state stays Active
  cover_fdi_receive_reopened_within_active: cover property (
      is_active(pl_state_sts) throughout
        ($fell(lp_rx_active_sts) ##[1:$] $rose(lp_rx_active_sts))
  );

  // Down from Reset, after the receiver was opened there
  cover_fdi_receive_closed_from_reset_to_down_state: cover property (
      $fell(lp_rx_active_sts) && pl_state_sts == STS_RESET ##[1:$]
        $past(pl_state_sts) == STS_RESET &&
        pl_state_sts inside {STS_LINKRESET, STS_DISABLED}
  );

  cover_fdi_receive_linkerror_while_open: cover property (
      is_active($past(pl_state_sts)) && pl_state_sts == STS_LINKERROR &&
      pl_rx_active_req && lp_rx_active_sts
  );

endmodule
