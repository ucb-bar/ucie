// Binds the checker of protocol_layer to the build with separate clocks, and
// holds the assumptions on the clocks and the inputs of that build

bind ProtocolLayerView protocol_layer_fv u_fv (
  .tracked_tag(), .start_tracking_tx(), .start_tracking_rx(),
  .start_tracking_error(), .*);

module protocol_layer_clocks_props
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic tx_clk,
  input logic rx_clk,
  input logic rst,
  input logic chip_rst,
  input logic dom_rst,
  input logic tx_rst,
  input logic rx_rst,
  input logic fdi_lpStallAck,
  input logic [3:0] fdi_plStateSts,
  input logic fdi_plInbandPres,
  input logic fdi_plRxActiveReq,
  input logic fdi_plCError,
  input logic fdi_plNfError,
  input logic fdi_plTrainError,
  input logic fdi_plPhyInRecenter,
  input logic fdi_plPhyInL1,
  input logic fdi_plPhyInL2,
  input logic [3:0] fdi_plProtocol,
  input logic [3:0] fdi_plProtocolFlitFmt,
  input logic fdi_plProtocolVld,
  input logic fdi_plStallReq,
  input logic [2:0] fdi_plSpeedmode,
  input logic fdi_plMaxSpeedmode,
  input logic [2:0] fdi_plLnkCfg,
  input logic fdi_plClkReq,
  input logic fdi_plWakeAck,
  input logic [NC-1:0] fdi_plCfg,
  input logic fdi_plCfgVld,
  input logic fdi_plCfgCrd,
  input logic ctrl_requestActive,
  input logic ctrl_requestRetrain,
  input logic ctrl_requestLinkReset,
  input logic ctrl_requestDisable,
  input logic ctrl_requestLinkError,
  input logic ctrl_corrProtoReport,
  input logic ctrl_nonFatalProtoReport,
  input logic ctrl_fatalProtoReport,
  input logic fdi_plTrdy,
  input logic mainbandTx_valid,
  input logic [8*N_BYTES-1:0] mainbandTx_bits_data
);

  // Proof starts in reset, and the control clock has at least one edge in
  // every reset. Without that edge, a register of this clock domain would keep
  // an arbitrary value while the resets of the other two domains are released.
  logic started, clk_edge_seen;
  wire outside_chip_reset = rst || !chip_rst;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) started <= 1'b0;
    else started <= 1'b1;
  end
  always_ff @(posedge clk or posedge outside_chip_reset) begin
    if (outside_chip_reset) clk_edge_seen <= 1'b0;
    else clk_edge_seen <= 1'b1;
  end

  assume_protocol_layer_starts_in_reset: assume property (
      !started |-> chip_rst
  );

  assume_protocol_layer_clk_edge_in_reset: assume property (
      $past(chip_rst) && !chip_rst |-> $past(clk_edge_seen)
  );

  // Clocks have no fixed ratio, and the two data clocks may be parked for
  // any time. The Physical Layer restarts the transmit clock for a stall or a
  // pending word, and provides one more edge after that.
  assume_protocol_layer_clk_goes_high: assume property (s_eventually clk);

  assume_protocol_layer_clk_goes_low: assume property (s_eventually !clk);
  wire tx_work_pending = fdi_plStallReq || fdi_lpStallAck ||
    is_active(fdi_plStateSts) && mainbandTx_valid;
  logic tx_work_pending_q;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) tx_work_pending_q <= 1'b0;
    else tx_work_pending_q <= tx_work_pending;
  end
  wire tx_clock_required = tx_work_pending || tx_work_pending_q;

  assume_protocol_layer_tx_clk_goes_high_if_required: assume property (
      tx_clock_required |-> s_eventually (tx_clk || !tx_clock_required)
  );

  assume_protocol_layer_tx_clk_goes_low_if_required: assume property (
      tx_clock_required |-> s_eventually (!tx_clk || !tx_clock_required)
  );

  // Receive clock has at most eight edges in one control clock cycle.
  // Without a limit, pl_error could report more events than can cross. The
  // build requires 1.25, which is 32 GT/s with words of 32 UI and a control
  // clock of 800 MHz.
  localparam int MAX_RX_EDGES = 8;
  logic [3:0] rx_edge_count, rx_edge_count_q;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) rx_edge_count <= '0;
    else rx_edge_count <= rx_edge_count + 1'b1;
  end
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rx_edge_count_q <= '0;
    else rx_edge_count_q <= rx_edge_count;
  end

  assume_protocol_layer_rx_clk_rate_bounded: assume property (
      @(posedge rx_clk)
      4'(rx_edge_count - rx_edge_count_q) < 4'(MAX_RX_EDGES)
  );

  // Control and transmit inputs are driven by registers of their clock
  // domains, so they change only with a rising edge. The received word is free
  // between the edges.
  wire [$bits({
    fdi_plStateSts, fdi_plInbandPres, fdi_plRxActiveReq, fdi_plCError,
    fdi_plNfError, fdi_plTrainError, fdi_plPhyInRecenter, fdi_plPhyInL1,
    fdi_plPhyInL2, fdi_plProtocol, fdi_plProtocolFlitFmt, fdi_plProtocolVld,
    fdi_plStallReq, fdi_plSpeedmode, fdi_plMaxSpeedmode, fdi_plLnkCfg,
    fdi_plClkReq, fdi_plWakeAck, fdi_plCfg, fdi_plCfgVld, fdi_plCfgCrd,
    ctrl_requestActive, ctrl_requestRetrain, ctrl_requestLinkReset,
    ctrl_requestDisable, ctrl_requestLinkError, ctrl_corrProtoReport,
    ctrl_nonFatalProtoReport, ctrl_fatalProtoReport})-1:0] control_inputs = {
    fdi_plStateSts, fdi_plInbandPres, fdi_plRxActiveReq, fdi_plCError,
    fdi_plNfError, fdi_plTrainError, fdi_plPhyInRecenter, fdi_plPhyInL1,
    fdi_plPhyInL2, fdi_plProtocol, fdi_plProtocolFlitFmt, fdi_plProtocolVld,
    fdi_plStallReq, fdi_plSpeedmode, fdi_plMaxSpeedmode, fdi_plLnkCfg,
    fdi_plClkReq, fdi_plWakeAck, fdi_plCfg, fdi_plCfgVld, fdi_plCfgCrd,
    ctrl_requestActive, ctrl_requestRetrain, ctrl_requestLinkReset,
    ctrl_requestDisable, ctrl_requestLinkError, ctrl_corrProtoReport,
    ctrl_nonFatalProtoReport, ctrl_fatalProtoReport};

  assume_protocol_layer_control_inputs_synchronous: assume property (
      !$rose(clk) |-> $stable(control_inputs)
  );

  assume_protocol_layer_tx_inputs_synchronous: assume property (
      !$rose(tx_clk) |->
        $stable({fdi_plTrdy, mainbandTx_valid, mainbandTx_bits_data})
  );

endmodule

bind ProtocolLayerView protocol_layer_clocks_props u_clocks (.*);
