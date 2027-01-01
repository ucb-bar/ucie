// Assumptions of the two flit path checkers on the gates and the format in use,
// proven where the Adapter's mainband drives them. Those on the FDI user aren't
// included.

module flit_tx_driver_props
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [3:0] format,
  input logic open,
  input logic sink,
  input logic busy,
  input logic retry_on,
  input logic retry_run,
  input logic [2:0] retry_may
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Each level is synchronized separately, so two may be high for a while when
  // all gates are closed
  assert_flit_tx_format_built: assert property (
      open || sink || busy |-> $onehot0(format)
  );

  assert_flit_tx_format_stable_while_open_or_busy: assert property (
      ##1 !$stable(format) |-> !open && $past(!open && !busy)
  );
  if (N_BYTES < FLIT_BYTES) begin : g_flit_beats
    wire mid_flit = FlitTx.place != 0;

    assert_flit_tx_sink_held_through_flit: assert property (
        sink && mid_flit |=> sink || !mid_flit
    );
  end

  // Payload flit is the only kind that starts without Retry
  assert_flit_tx_payload_always_allowed_without_retry: assert property (
      !retry_on |-> retry_may == 3'b001 && retry_run == open
  );

  assert_flit_tx_new_flits_allowed_only_while_open: assert property (
    retry_run |-> open);

  assert_flit_tx_raw_has_no_retry: assert property (
      open || busy |-> format != '0 || !retry_on
  );

  assert_flit_tx_retry_stable_while_open_or_busy: assert property (
      ##1 !$stable(retry_on) |-> !open && $past(!open && !busy)
  );

endmodule

bind FlitTx flit_tx_driver_props u_driver (
  .clk(clock), .rst(reset), .open(io_open), .sink(io_sink), .busy(io_busy),
  .retry_on(io_retryOn), .retry_run(io_retry_run),
  .retry_may({io_retry_may_nop, io_retry_may_replay, io_retry_may_payload}),
  .format({io_format_endHeader, io_format_startHeader, io_format_latOpt,
           io_format_latOptOptional}));

module flit_rx_driver_props
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [3:0] format,
  input logic open,
  input logic over,
  input logic busy,
  input logic retry_on,
  input logic number_rst
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Beat that holds a whole flit is never inside one
  logic mid_flit;
  if (N_BYTES < FLIT_BYTES) assign mid_flit = FlitRx.place != 0;
  else assign mid_flit = 1'b0;

  if (N_BYTES < FLIT_BYTES) begin : g_flit_cut
    assert_flit_rx_no_fill_with_gate_open: assert property (over |-> !open);
  end

  assert_flit_rx_opens_only_between_flits: assert property (
    $rose(open) |-> !mid_flit);

  assert_flit_rx_format_built: assert property ($onehot0(format));

  // `rst` is asserted with each change of the format, so these flops never hold
  // the previous format
  logic begun;
  logic [3:0] format_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {begun, format_q} <= '0;
    else {begun, format_q} <= {1'b1, format};
  end

  assert_flit_rx_format_stable_while_open_or_busy: assert property (
      !begun || format == format_q || !open && !busy
  );
  logic retry_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) retry_q <= 1'b0;
    else retry_q <= retry_on;
  end

  assert_flit_rx_retry_stable_while_open_or_busy: assert property (
      !begun || retry_on == retry_q || !open && !busy
  );

  assert_flit_rx_raw_has_no_retry: assert property (
      format != '0 || !retry_on
  );

  // New Link starts with every gate closed, and so does each time in Active.
  // The gate's own reset ends a flit, with one clock on the next edge.
  assert_flit_rx_shut_during_number_reset: assert property (
      disable iff (1'b0) number_rst |-> !open && (!mid_flit || rst)
  );

  assert_flit_rx_shut_in_reset: assert property (
      disable iff (1'b0) rst |-> !open
  );

endmodule

bind FlitRx flit_rx_driver_props u_driver (
  .clk(clock), .rst(reset), .open(io_open), .over(io_over),
  .busy(io_busy), .retry_on(io_retry_on), .number_rst(io_retry_reset),
  .format({io_format_endHeader, io_format_startHeader, io_format_latOpt,
           io_format_latOptOptional}));

module retry_tx_driver_props
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic on,
  input logic open,
  input logic sink,
  input logic busy,
  input logic epoch,
  input logic [19:0] settings,
  input logic record_valid,
  input logic has_ack,
  input logic [7:0] number,
  input logic [7:0] good
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Retry's settings are stable from before the gate opens until everything has
  // been sent
  assert_retry_tx_settings_stable_while_open_or_busy: assert property (
      ##1 !$stable(settings) |-> !open && $past(!open && !busy) || !on
  );

  assert_retry_tx_flit_time_not_zero: assert property (
    on && open |-> settings[19:12] != 0);

  assert_retry_tx_opens_only_when_idle: assert property (
    $rose(open) |-> $past(!busy));

  assert_retry_tx_epoch_changes_only_when_shut: assert property (
    ##1 !$stable(epoch) |-> !open && !busy);

  // Receive side never sends an Ack of 0, as 0 is not a sequence number.
  // With separate clocks this is checked at the record queue input on `rx_clk`
  // instead, and the queue passes records on unchanged.
  if (!SEPARATE) begin : g_record
    assert_retry_tx_record_number: assert property (
        record_valid && has_ack |-> number != 0
    );

    assert_retry_tx_record_good: assert property (record_valid |-> good != 0);
  end

endmodule

bind RetryTx retry_tx_driver_props u_driver (
  .clk(clock), .rst(reset), .on(io_control_on), .open(io_control_open),

  // Gate echo comes from the path in use
  .sink(txSink.io_out), .busy(txGate.io_echo), .epoch(io_control_epoch),
  .settings({io_control_settings_flitTime, io_control_settings_ignoreTime}),
  .record_valid(io_record_valid), .has_ack(io_record_bits_hasAck),
  .number(io_record_bits_number), .good(io_record_bits_good));

module flit_record_driver_props (
  input logic rx_clk,
  input logic rx_rst,
  input logic in_valid,
  input logic in_bits_hasAck,
  input logic [7:0] in_bits_number,
  input logic [7:0] in_bits_good
);

  assert_record_queue_record_numbers_not_zero: assert property (
    @(posedge rx_clk) disable iff (rx_rst)
    in_valid |-> in_bits_good != 0 && (!in_bits_hasAck || in_bits_number != 0));

endmodule

bind FlitRecordQueue flit_record_driver_props u_driver (
  .rx_clk(io_srcClock), .rx_rst(io_srcReset), .in_valid(io_in_valid),
  .in_bits_hasAck(io_in_bits_hasAck), .in_bits_number(io_in_bits_number),
  .in_bits_good(io_in_bits_good));
