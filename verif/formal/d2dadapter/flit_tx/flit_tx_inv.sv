// Proof helpers that relate the position and CRC registers of the transmit path
// to those of the checker

module flit_tx_inv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
  import spec_flit_crc_pkg::*;
#(
  localparam int BEATS = FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1
) (
  input logic clk,
  input logic rst,
  input logic raw,
  input logic in_flit,
  input logic waits,
  input logic [BEAT_W-1:0] spec_place,
  input logic committed,
  input logic busy,
  input logic sink,
  input logic fdi_offer,
  input logic [2:0] kind_held,
  input logic [2:0] dut_kind_held,
  input logic [1:0] command_held,
  input logic [7:0] number_held,
  input logic [1:0] broken_before,
  input crc_t sum_so_far,
  input crc_t first_passed
);

  wire word_pending = in_flit || waits && !raw;

  // Protocol Layer keeps the offer that RDI has sampled, unless the Link
  // has ended
  wire i_offer = !(waits && !raw && kind_held[0]) || fdi_offer || sink;
  wire i_kind = !word_pending || dut_kind_held == kind_held && $onehot(kind_held);
  wire i_sequence = !word_pending ||
    FlitTxView.dut.sequence_r_command == command_held &&
    FlitTxView.dut.sequence_r_number == number_held;

  // With a whole flit in each beat there is no position to count, and no
  // earlier beat that could be corrupted
  wire i_committed = committed == word_pending && (!word_pending || busy && !raw);
  logic i_place, i_broken;
  if (BEATS > 1) begin : g_many_beats
    assign i_place = FlitTxView.dut.place == spec_place;
    assign i_broken = in_flit ?
      {FlitTxView.dut.brokenHeld_1, FlitTxView.dut.brokenHeld_0} ==
        broken_before && (broken_before == 0 || kind_held[1]) :
      broken_before == 0 && (!word_pending ||
      {FlitTxView.dut.brokenHeld_1, FlitTxView.dut.brokenHeld_0} == 0);
  end else assign {i_place, i_broken} = {1'b1, broken_before == 0};

  // Helpers depend on each other, so they are one property
  assert_flit_tx_inv_registers_match_reference: assert property (@(posedge clk) disable iff (rst)
    i_committed && i_offer && i_kind && i_sequence && i_place && i_broken);

  // Larger beats bring a whole half, so no partial CRC has to wait
  if (N_BYTES < MESSAGE_BYTES) begin : g_waits
    wire crc_t first_part = FlitTxView.dut.crc.firstPart;
    for (genvar b = 0; b < CRC_BITS; b++) begin : g_bit
      assert_flit_tx_inv_first_crc_partial_matches: assert property (
          @(posedge clk) disable iff (rst)
          spec_place[0] |-> first_part[b] == sum_so_far[b]
      );
    end
  end

  // CRC of the first half waits for the last beat
  if (BEATS > 1) begin : g_first_waits
    wire crc_t first_crc = FlitTxView.dut.crc.firstCrc;
    for (genvar b = 0; b < CRC_BITS; b++) begin : g_bit
      assert_flit_tx_inv_first_crc_held: assert property (
          @(posedge clk) disable iff (rst)
          int'(spec_place) >= BEATS / 2 |-> first_crc[b] == first_passed[b]
      );
    end
  end

endmodule

bind FlitTxView flit_tx_inv u_inv (
  .clk, .rst, .raw(u_fv.raw), .in_flit(u_fv.in_flit), .waits(u_fv.waits),
  .spec_place(u_fv.place), .committed(dut.committed), .busy, .sink,
  .fdi_offer(u_fv.fdi_offer),
  .kind_held(u_fv.kind_held),
  .dut_kind_held({dut.kindHeld_nop, dut.kindHeld_replay,
    dut.kindHeld_payload}),
  .command_held(u_fv.command_held), .number_held(u_fv.number_held),
  .broken_before(u_fv.broken_before), .sum_so_far(u_fv.sum_so_far),
  .first_passed(u_fv.first_passed));
