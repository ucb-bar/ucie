// Checker of adapter_mainband, with each side on its own clock

bind AdapterMainbandView adapter_mainband_fv u_fv (
  // Flit paths connect to RDI through the parity block. During a parity
  // beat they see `pl_trdy` or `pl_valid` low.
  .rdi_irdy(dut.parityTx.io_irdy), .rdi_valid(dut.parityTx.io_valid),
  .rdi_data(dut.parityTx.io_data), .rdi_trdy(dut.parityTx.io_trdy),
  .rdi_rx_valid(dut.rx.io_rdi_valid), .parity_goes(dut.parityTx.io_busy),
  .sink_shut(dut.io_state_txSinkSettled && !dut.io_state_txSinkCmd),
  .sink_settled(dut.io_state_txSinkSettled),
  .path_own_beat(!dut.flitTx.io_retry_kind_payload),
  .path_error(dut.rx.io_flitError), .rx_open(dut.rx.io_open),
  .record_in(dut.records.io_in_valid), .rx_good(dut.rx.state_good),
  .path_lost_place(dut.rx.io_retry_lostPlace),
  .engine_on(dut.retryTx.io_control_on),
  .engine_gives_up(dut.retryTx.io_control_events_timedOut ||
                   dut.retryTx.io_control_events_outOfTries ||
                   dut.retryTx.io_control_events_handshakeFailed),
  .rx_goes_on(dut.rxGate.io_tail_goesOn), .rx_clear(dut.rxGate.io_tail_clear),
  .rx_at_rest(dut.rxClockWatch.io_still), .tx_sink_acts(dut.txSink.out),
  .crossing_error(dut.flitError_events.io_event),
  .crossing_rearm(dut.flitError_events.io_rearm),
  .crossing_report(dut.flitError_events.io_report), .*);

// Clock assumptions. The clocks have no fixed ratio.
module adapter_mainband_clocks_props
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic tx_clk,
  input logic rx_clk,
  input logic rst,
  input logic chip_rst,
  input logic dom_rst,
  input logic rx_rst,

  // Free input, high while the remote runs its clock
  input logic rx_run_in
);

  // Rules without a clocking event hold in every time step

  // Start is a reset like any other, and the control clock has at least one
  // edge in each reset
  logic started, ticked;
  wire no_reset = rst || !chip_rst;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) started <= 1'b0;
    else started <= 1'b1;
  end
  always_ff @(posedge clk or posedge no_reset) begin
    if (no_reset) ticked <= 1'b0;
    else ticked <= 1'b1;
  end

  assume_adapter_mainband_start_in_reset: assume property (
      !started |-> chip_rst
  );

  assume_adapter_mainband_clk_in_reset: assume property (
      $past(chip_rst) && !chip_rst |-> $past(ticked)
  );

  // Control clock never stops, and the transmit clock of the PHY runs while
  // RDI is Active
  assume_adapter_mainband_clk_runs: assume property (s_eventually clk);

  assume_adapter_mainband_clk_runs_low: assume property (
      s_eventually !clk
  );

  assume_adapter_mainband_tx_runs: assume property (s_eventually tx_clk);

  assume_adapter_mainband_tx_runs_low: assume property (
      s_eventually !tx_clk
  );

  // Remote may start and stop its clock at any time. At 4 GT/s, the slowest
  // rate, a running rxDivClk has an edge every serRatio / 5 control clocks. At
  // most eight edges fall into one control clock, as errors could overtake each
  // other otherwise.
  localparam int GAP = (SER_RATIO + 4) / 5;
  localparam int MAX_RX_EDGES = 8;
  logic rx_run, run_q;
  logic [3:0] rx_edges, rx_seen, gap;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) rx_edges <= '0;
    else rx_edges <= rx_edges + 4'd1;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rx_run <= 1'b0;
      run_q <= 1'b0;
      rx_seen <= '0;
      gap <= '0;
    end else begin
      rx_run <= rx_run_in;
      run_q <= rx_run;
      rx_seen <= rx_edges;
      gap <= rx_edges != rx_seen || !rx_run || !run_q ? '0 :
             gap == '1 ? gap : gap + 4'd1;
    end
  end

  assume_adapter_mainband_idle_rx_clock_reported: assume property (@(posedge rx_clk) rx_run);

  assume_adapter_mainband_rx_clock_rate_matches_tx: assume property (@(posedge clk)
    rx_run |-> gap < GAP);

  assume_adapter_mainband_max_rx_clock_period: assume property (
      4'(rx_edges - rx_seen) <= 4'(MAX_RX_EDGES)
  );

  cover_adapter_mainband_rx_clock_idle: cover property (@(posedge clk)
    $fell(rx_run) ##[1:$] $rose(rx_run));

endmodule

bind AdapterMainbandView adapter_mainband_clocks_props u_clocks (
  .rx_run_in(), .*);

bind AdapterMainbandView adapter_mainband_injection_props u_injection (
  .tx_clk(tx_clk), .enable(inject_enable), .count(inject_count),
  .busy(inject_busy),
  .flip(dut.injection.io_flit_flip), .free(dut.injection.io_flit_free),
  .done(dut.injection.io_flit_done), .*);

bind AdapterMainbandView adapter_mainband_parity_props u_parity (
  .tx_closed(u_fv.tx_closed),
  .tx_on(dut.parityTx.io_on), .tx_inserts(dut.parityTx.io_inserts),
  .rx_on(dut.parityRx.io_on), .rx_inserts(dut.parityRx.io_inserts),
  .tx_parity(dut.parityTx.isParity), .rx_parity(dut.parityRx.isParity),
  .rx_parity_rst(dut.parityRx.reset), .tx_due_in(), .rx_due_in(),
  .rx_errors(dut.parityRx.io_errors), .lane(), .rx_error_in(),
  .tx_acts(dut.parityTx.io_sink), .*);

// Checks the signals that are combined into the echo of the transmit gate ahead
// of its synchronizer
module adapter_mainband_echo_props
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
(
  input logic tx_clk,
  input logic tx_rst,
  input logic busy_256b,
  input logic busy_parity
);

  default clocking cb @(posedge tx_clk); endclocking
  default disable iff (tx_rst);

  // 68B path exists only if its format is built
  logic busy_68b;
  if (FORMATS[FLIT_68B]) begin : g_68b
    assign busy_68b = AdapterMainbandView.dut.flit68Tx.io_busy;
  end else begin : g_only_256b
    assign busy_68b = 1'b0;
  end

  // If one signal falls while another rises, the OR of them can glitch low,
  // which looks like a shut gate. At least one signal therefore stays high over
  // the change.
  wire [2:0] busy = {busy_parity, busy_68b, busy_256b};

  assert_adapter_mainband_echo_sources_overlap: assert property (
      ##1 busy != '0 && $past(busy) != '0 |-> (busy & $past(busy)) != '0
  );

  // 68B path follows the gate also while another format is in use. It can
  // fall as parity rises, and then the other path stays high.
  assert_adapter_mainband_echo_256b_parity_no_swap_in_one_cycle: assert property (
      ##1 !($fell(busy_256b) && $rose(busy_parity)) &&
      !($rose(busy_256b) && $fell(busy_parity))
  );

  assert_adapter_mainband_echo_256b_68b_no_swap_in_one_cycle: assert property (
      ##1 !($fell(busy_256b) && $rose(busy_68b)) &&
      !($rose(busy_256b) && $fell(busy_68b))
  );

  cover_adapter_mainband_echo_passes_from_256b_to_parity: cover property (
      ##1 $fell(busy_256b) && busy_parity
  );

endmodule

bind AdapterMainbandView adapter_mainband_echo_props u_echo (
  .busy_256b(dut.flitTx.io_busy), .busy_parity(dut.parityTx.io_busy), .*);
