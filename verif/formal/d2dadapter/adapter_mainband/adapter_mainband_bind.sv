// Build with one clock has no ports for the other two clocks

bind AdapterMainbandView adapter_mainband_fv u_fv (
  // Flit paths connect to RDI through the parity block. During a parity
  // beat they see `pl_trdy` or `pl_valid` low.
  .rdi_irdy(dut.parityTx.io_irdy), .rdi_valid(dut.parityTx.io_valid),
  .rdi_data(dut.parityTx.io_data), .rdi_trdy(dut.parityTx.io_trdy),
  .rdi_rx_valid(dut.rx.io_rdi_valid), .parity_goes(dut.parityTx.io_busy),
  .sink_shut(dut.io_state_txSinkSettled && !dut.io_state_txSinkCmd),
  .sink_settled(dut.io_state_txSinkSettled),
  .path_own_beat(!dut.flitTx.io_retry_kind_payload),
  .tx_clk(clk), .rx_clk(clk),
  .path_error(dut.rx.io_flitError), .rx_open(dut.rx.io_open),
  .record_in(dut.records.io_in_valid), .rx_good(dut.rx.state_good),
  .path_lost_place(dut.rx.io_retry_lostPlace),
  .engine_on(dut.retryTx.io_control_on),
  .engine_gives_up(dut.retryTx.io_control_events_timedOut ||
                   dut.retryTx.io_control_events_outOfTries ||
                   dut.retryTx.io_control_events_handshakeFailed),
  .rx_goes_on(u_fv.flit_waits), .rx_clear(rx_shut),
  .rx_at_rest(1'b0), .tx_sink_acts(1'b0),
  .crossing_error(1'b0), .crossing_rearm(1'b0),
  .crossing_report(dut.flitError_events.io_report), .*);

bind AdapterMainbandView adapter_mainband_injection_props u_injection (
  .tx_clk(clk), .enable(inject_enable), .count(inject_count),
  .busy(inject_busy),
  .flip(dut.injection.io_flit_flip), .free(dut.injection.io_flit_free),
  .done(dut.injection.io_flit_done), .*);

bind AdapterMainbandView adapter_mainband_parity_props u_parity (
  .tx_clk(clk), .rx_clk(clk), .tx_rst(dom_rst), .rx_rst(dom_rst),
  .tx_closed(u_fv.tx_closed),
  .tx_on(dut.parityTx.io_on), .tx_inserts(dut.parityTx.io_inserts),
  .rx_on(dut.parityRx.io_on), .rx_inserts(dut.parityRx.io_inserts),
  .tx_parity(dut.parityTx.isParity), .rx_parity(dut.parityRx.isParity),
  .rx_parity_rst(dut.parityRx.reset), .tx_due_in(), .rx_due_in(),
  .rx_errors(dut.parityRx.io_errors), .lane(), .rx_error_in(),
  .tx_acts(dut.parityTx.io_sink), .*);
