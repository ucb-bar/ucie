// Proof helpers that relate the registers of the 68B receive path to the
// reference stream of the checker

module flit68b_rx_inv
  import verif_cfg_pkg::*;
#(
  localparam int SLOT_BYTES = 4
) (
  input logic clk,
  input logic rst,
  input logic number_rst,
  input logic retry_on,

  // Signals of the checker
  input logic lost,
  input logic seen,
  input logic began,
  input logic pausing,
  input logic doubt,
  input logic [6:0] first_byte,
  input logic [1:0] chunk_place,
  input logic [2:0] zeros,
  input logic [8*N_BYTES-1:0] last_beat,
  input logic [7:0] expected,
  input logic [7:0] count,
  input logic nak_scheduled,
  input logic in_step,

  // Signals of the receive path
  input logic failed,
  input logic last_valid,
  input logic dut_began,
  input logic [3:0] began_slot,
  input logic [15:0] began_header,
  input logic [1:0] dut_place,
  input logic [2:0] zeros_left,
  input logic [8*N_BYTES-1:0] last,
  input logic dut_doubt,
  input logic [7:0] state_good,
  input logic [7:0] state_count,
  input logic state_nak,
  input logic dut_in_step
);

  wire i_lost = failed == lost;
  wire i_seen = last_valid == seen && (!seen || last == last_beat) &&
    (seen || !began && !pausing && !doubt && chunk_place == 0);
  wire i_began = dut_began == began && !(began && pausing) &&
    (began ? int'(first_byte) == SLOT_BYTES * int'(began_slot) &&
      first_byte < 7'(N_BYTES) &&
      began_header == 16'(last_beat >> (8 * first_byte)) : first_byte == 0);
  wire i_place = dut_place == chunk_place;
  wire [2:0] still = 3'(4 - int'(chunk_place)) +
    (zeros == 0 && chunk_place == 2'd3 ? 3'd4 : 3'd0);
  wire i_zeros = pausing == (zeros_left != 0) &&
    (pausing ? zeros_left == still && zeros != 0 &&
      int'(zeros) + int'(zeros_left) inside {[2:5]} : zeros == 0);
  wire i_doubt = (lost || dut_doubt == doubt) && (!doubt || retry_on);
  wire i_step = dut_in_step == in_step;

  // Sequence numbers aren't cleared by the reset of the gate, and the
  // stream isn't cleared by the reset of the numbers
  wire i_numbers = number_rst ||
    state_good == (expected == 8'd1 ? 8'd255 : expected - 8'd1) &&
    state_count == count && state_nak == nak_scheduled &&
    expected != 0 && count != 0;

  assert_flit_68b_rx_inv_registers_match_reference: assert property (
      @(posedge clk) disable iff (1'b0)
      (rst || i_lost && i_seen && i_began && i_place && i_zeros && i_doubt &&
        i_step) && i_numbers
  );

endmodule

bind Flit68RxView flit68b_rx_inv u_inv (
  .clk, .rst, .number_rst, .retry_on, .lost(u_fv.lost), .seen(u_fv.seen),
  .began(u_fv.began), .pausing(u_fv.pausing), .doubt(u_fv.doubt),
  .first_byte(u_fv.first_byte), .chunk_place(u_fv.chunk_place),
  .zeros(u_fv.zeros), .last_beat(u_fv.last_beat), .expected(u_fv.expected),
  .count(u_fv.count), .nak_scheduled(u_fv.nak_scheduled),
  .in_step(u_fv.in_step),
  .failed(dut.failed), .last_valid(dut.lastValid), .dut_began(dut.began),
  .began_slot(dut.beganSlot), .began_header(dut.beganHeader),
  .dut_place(dut.chunkPlace), .zeros_left(dut.zerosLeft), .last(dut.last),
  .dut_doubt(dut.doubt), .state_good(dut.state_good),
  .state_count(dut.state_count), .state_nak(dut.state_nak),
  .dut_in_step(dut.inStep));
