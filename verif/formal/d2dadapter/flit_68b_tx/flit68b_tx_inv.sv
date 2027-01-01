// Proof helpers that relate the registers of the 68B transmit path to the
// reference stream of the checker

module flit68b_tx_inv
  import verif_cfg_pkg::*;
#(
  localparam int SLOT_BYTES = 4,
  localparam int CRC_BYTES = 2
) (
  input logic clk,
  input logic rst,
  input logic on,
  input logic open,
  input logic busy,
  input logic sink,
  input logic fdi_offer,

  // Signals of the checker
  input logic waits,
  input logic in_stream,
  input logic pausing,
  input logic [1:0] chunk_place,
  input logic [6:0] first_byte,
  input logic [2:0] zeros,
  input logic [5:0] fills,
  input logic [2:0] held,
  input logic pause_held,
  input logic [15:0] header_held,
  input logic [N_BYTES-1:0][7:0] waiting,
  input logic [N_BYTES-1:0] is_crc_byte,
  input logic broken,
  input logic [N_BYTES-1:0][7:0] wrong,
  input logic retry_on,

  // Signals of the transmit path
  input logic dut_stream,
  input logic [4:0] slot,
  input logic [1:0] dut_place,
  input logic [2:0] zeros_left,
  input logic [5:0] dut_fills,
  input logic committed,
  input logic [2:0] dut_held,
  input logic dut_pause_held,
  input logic [1:0] command_held,
  input logic [7:0] number_held,
  input logic [15:0] pause_header,
  input logic [N_BYTES-1:0][7:0] tail
);

  wire i_committed = committed == waits;
  wire i_stream = dut_stream == in_stream && (!pausing || in_stream);
  wire i_slot = int'(first_byte) == SLOT_BYTES * int'(slot) &&
    first_byte <= 7'(N_BYTES) && (!pausing || first_byte == 0);
  wire i_place = dut_place == chunk_place;
  wire i_fills = dut_fills == fills;

  // Outside a stream all registers have their start values
  wire i_start = in_stream || chunk_place == 0 && first_byte == 0 &&
    zeros == 0 && !broken && waiting == '0;

  // Checker counts up, and the path counts down to the end
  wire [2:0] still = 3'(4 - int'(chunk_place)) +
    (zeros == 0 && chunk_place == 2'd3 ? 3'd4 : 3'd0);
  wire i_zeros = pausing == (zeros_left != 0) &&
    (!pausing ? zeros == 0 : zeros_left == still && zeros <= 3'd4 &&
      int'(zeros) + int'(zeros_left) inside {[2:5]});
  wire i_held = !waits || dut_held == held && dut_pause_held == pause_held &&
    $onehot0(held) && !(pause_held && held != 0) &&
    (held != 0 || pause_held || first_byte == 7'(N_BYTES) || pausing) &&
    (held == 0 && !pause_held || first_byte != 7'(N_BYTES) && !pausing) &&
    (!pause_held || in_stream);
  wire i_offer = !(waits && held[0]) || fdi_offer || sink;
  wire i_header = !waits || (held == 0 ||
    header_held == (retry_on ? {2'b00, command_held, number_held[3:0],
      1'b0, !held[2], 2'b00, number_held[7:4]} :
      {8'h00, 1'b0, !held[2], 6'h00})) &&
    (!pause_held || header_held == pause_header);
  wire i_busy = busy || !waits && !in_stream;
  wire i_on = on || !waits && !in_stream;

  assert_flit_68b_tx_inv_registers_match_reference: assert property (
    @(posedge clk) disable iff (rst)
    i_committed && i_stream && i_slot && i_place && i_fills && i_start &&
    i_zeros && i_held && i_offer && i_header && i_busy && i_on);

  // Bytes that wait for the next beat, with the CRC of the checker. They
  // end before the position at which the next flit starts.
  for (genvar i = 0; i < N_BYTES; i++) begin : g_byte
    assert_flit_68b_tx_inv_unfinished_bytes_match: assert property (
      @(posedge clk) disable iff (rst)
      tail[i] == waiting[i] ^ wrong[i]);

    assert_flit_68b_tx_inv_wrong_crc_bits_match: assert property (
      @(posedge clk) disable iff (rst)
      is_crc_byte[i] ? !broken || wrong[i] == '1 : wrong[i] == 0);

    assert_flit_68b_tx_inv_empty_bytes_are_zero: assert property (
      @(posedge clk) disable iff (rst)
      i >= int'(first_byte) |-> waiting[i] == 0 && !is_crc_byte[i]);
  end
  wire [N_BYTES-1:0] crc_place = N_BYTES'(3) << (first_byte - 7'(CRC_BYTES));

  assert_flit_68b_tx_inv_crc_bytes_at_expected_position: assert property (
    @(posedge clk) disable iff (rst)
    is_crc_byte == (is_crc_byte == 0 ? '0 : crc_place) &&
    (!broken || is_crc_byte != 0));

endmodule

bind Flit68TxView flit68b_tx_inv u_inv (
  .clk, .rst, .on, .open, .busy, .sink, .fdi_offer(u_fv.fdi_offer),
  .waits(u_fv.waits), .in_stream(u_fv.in_stream), .pausing(u_fv.pausing),
  .chunk_place(u_fv.chunk_place), .first_byte(u_fv.first_byte),
  .zeros(u_fv.zeros), .fills(u_fv.fills), .held(u_fv.held),
  .pause_held(u_fv.pause_held), .header_held(u_fv.header_held),
  .waiting(u_fv.waiting), .is_crc_byte(u_fv.is_crc_byte),
  .broken(u_fv.broken), .wrong(u_fv.wrong), .retry_on,
  .dut_stream(dut.inStream), .slot(dut.slot), .dut_place(dut.chunkPlace),
  .zeros_left(dut.zerosLeft), .dut_fills(dut.fills),
  .committed(dut.committed),
  .dut_held({dut.kindHeld_nop, dut.kindHeld_replay, dut.kindHeld_payload}),
  .dut_pause_held(dut.pauseHeld), .command_held(dut.sequence_r_command),
  .number_held(dut.sequence_r_number), .pause_header(dut.pauseHeader_r),
  .tail(dut.tail));
