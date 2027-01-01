// Proof helpers for an error on RDI that has to appear on FDI with separate
// clocks. The gate opens the path with the control clock and receives its own
// state back over the receive clock. While the handshake is open the path is
// open as well, or the Receiver is already closing.
module receive_way_inv #(
  parameter int STAGES
) (
  input logic clk,
  input logic rst,
  input logic rx_clk,
  input logic rx_rst,
  input logic rdi_error,
  input logic fdi_error,
  input logic receiver_open,
  input logic way_open,
  input logic error_owed,

  // Requester has started to close and doesn't reopen
  input logic closing,

  // Requester enables the path for words of the remote
  input logic wanted,
  input logic gate_active,
  input logic gate_parked,

  // State of the gate on its path through the receive clock and back, with
  // the gate itself as the top bit. A first flop takes its value from d1 or d2
  // of the model, so it is placed between the two.
  input logic [STAGES-1:0] echo_way
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Gate moves only once its last move has returned, so at most one move is
  // in flight. A stopped receive clock may leave one in the path.
  wire [STAGES-1:0] moves =
    echo_way ^ {echo_way[STAGES-1], echo_way[STAGES-1:1]};

  assert_receive_way_inv_receive_way_one_move: assert property (
      !gate_parked |-> $countones(moves) <= 1
  );

  assert_receive_way_inv_receive_way_shut: assert property (
      way_open && !gate_active |-> closing
  );

  // rx_clk may have edges between two of clk, so these hold at any time
  always_comb begin
    if (!rst) begin

      assert_receive_way_inv_receive_way_between: assert (!way_open || gate_active || closing);
  end
  end
  always_comb begin
    if (!rst) begin

      assert_receive_way_inv_receive_way_wanted: assert (!wanted || !closing);
  end
  end

  assert_receive_way_inv_receive_way_through: assert property (
      @(posedge rx_clk) disable iff (rx_rst)
      rdi_error && gate_active |-> fdi_error
  );

  // Only an error that arrives while the Receiver closes therefore stays
  // pending
  assert_receive_way_inv_receive_way_pending: assert property (
      error_owed |-> closing && receiver_open
  );

  cover_receive_way_inv_receive_way_pending: cover property (error_owed);

endmodule

bind D2DAdapterView receive_way_inv #(.STAGES(11)) u_inv_receive_way (
  .clk, .rst(dom_rst), .rx_clk, .rx_rst(u_fv.rx_rst_checks),
  .rdi_error(rdi_plError), .fdi_error(fdi_plError),
  .receiver_open(u_fv.u_mainband.receiver_open),
  .way_open(u_fv.u_mainband.way_open),
  .error_owed(u_fv.u_mainband.error_owed),
  .closing(dut.linkManager.rxActive.closingReg),
  .wanted(dut.linkManager.io_rx_path_wanted),
  .gate_active(dut.d2dMainband.rxGate.active),
  .gate_parked(dut.d2dMainband.rxGate.parked),
  .echo_way({
    dut.d2dMainband.rxGate.active,
`ifdef SYNC3_SKEW
    dut.d2dMainband.u_skew_rxDevice_late_REG.d1,
    dut.d2dMainband.rxDevice_late_REG,
    dut.d2dMainband.u_skew_rxDevice_late_REG.d2,
`else
    // Without the models a first flop takes its value at once, so the entries
    // before and after it are the flop itself
    {3{dut.d2dMainband.rxDevice_late_REG}},
`endif
    dut.d2dMainband.rxDevice_late_REG_1,
    dut.d2dMainband.rxDevice_late,
`ifdef SYNC3_SKEW
    dut.d2dMainband.rxGate.u_skew_echo_REG.d1,
    dut.d2dMainband.rxGate.echo_REG,
    dut.d2dMainband.rxGate.u_skew_echo_REG.d2,
`else
    {3{dut.d2dMainband.rxGate.echo_REG}},
`endif
    dut.d2dMainband.rxGate.echo_REG_1,
    dut.d2dMainband.rxGate.echo}));
