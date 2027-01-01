// Proof helpers that relate the registers of the receive path to those of the
// checker

module flit_rx_inv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
  import spec_flit_crc_pkg::*;
  import spec_retry_pkg::*;
#(
  localparam int BEATS = FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1
) (
  input logic clk,
  input logic rst,
  input logic number_rst,
  input logic lost,
  input logic failed,
  input logic [BEAT_W-1:0] spec_place,
  input crc_t sum_so_far,
  input crc_t first_passed,
  input logic retry_on,
  input logic in_step,
  input logic nak_scheduled,
  input number_t expected,
  input number_t count,
  input logic has_first,
  input logic would_take,
  input logic models_agree,
  input logic part_bad,
  input logic [15:0] header_passed,
  input format_t format
);

  // After a lost word or a lost position the flit is filled to its end, and
  // none of it counts
  wire made_up = lost;

  // Registers that are cleared by the reset of the gate
  wire i_failed = failed == lost;
  wire i_in_step = FlitRxView.dut.inStep == in_step;

  // With a whole flit in each beat no state remains for a later beat
  logic i_header, i_first_bad, i_first_kept;
  if (BEATS > 1) begin : g_many_beats
    logic header_over, second_half;
    always_comb begin
      header_over = 1'b0;
      for (int f = END_HEADER; f <= LAT_OPT_OPTIONAL; f++) begin
        if (format[f] && int'(spec_place) > header_byte(f) / N_BYTES) begin
          header_over = 1'b1;
        end
      end
    end
    assign second_half = halves_alone(format) && int'(spec_place) >= BEATS / 2;

    // All other helpers depend on this one
    assert_flit_rx_inv_beat_position_matches_reference: assert property (
      @(posedge clk) disable iff (rst)
      FlitRxView.dut.place == spec_place);
    assign i_header = !header_over || made_up ||
      FlitRxView.dut.isNop_r == is_nop(header_passed) &&
      FlitRxView.dut.undefined_r == (is_undefined(header_passed) ||
        retry_on && command_of(header_passed) == NO_COMMAND) &&
      FlitRxView.dut.flit_command_r == command_of(header_passed) &&
      FlitRxView.dut.flit_number_r == number_of(header_passed);

    // Whether the first half was bad, unless the flit has filler bytes
    assign i_first_bad = spec_place == 0 ? !part_bad : made_up ||
      part_bad == (second_half && FlitRxView.dut.firstBad);

    // Good first half was delivered, in this flit or in an earlier copy of it
    assign i_first_kept = !(retry_on && second_half) || made_up || part_bad ||
      !would_take || has_first;
  end else
    assign {i_header, i_first_bad, i_first_kept} = {2'b11, !part_bad};

  // State for the sequence numbers. It is kept through a Retrain, and a new
  // Link resets it.
  wire i_numbers = FlitRxView.dut.state_good == previous(expected) &&
    FlitRxView.dut.state_count == count &&
    FlitRxView.dut.state_nak == nak_scheduled && expected != 0 &&
    count != 0;
  wire i_has_first = FlitRxView.dut.halfUsed == has_first;

  // Helpers depend on each other, so they are one property
  wire i_flit = rst || i_failed && i_in_step && i_header &&
    i_first_bad && i_first_kept;
  wire i_link = models_agree && (number_rst || i_numbers && i_has_first);

  assert_flit_rx_inv_registers_match_reference: assert property (
      @(posedge clk) disable iff (1'b0) i_flit && i_link
  );

  // Larger beats bring a whole half, so no partial CRC has to wait
  if (N_BYTES < MESSAGE_BYTES) begin : g_waits
    wire crc_t first_part = FlitRxView.dut.crc.firstPart;
    for (genvar b = 0; b < CRC_BITS; b++) begin : g_bit
      assert_flit_rx_inv_first_crc_partial_matches: assert property (
          @(posedge clk) disable iff (rst)
          spec_place[0] |-> first_part[b] == sum_so_far[b]
      );
    end
  end

  // CRC of the first half waits for the end of the flit
  if (BEATS > 1) begin : g_first
    wire crc_t first_crc = FlitRxView.dut.crc.firstCrc;
    for (genvar b = 0; b < CRC_BITS; b++) begin : g_bit
      assert_flit_rx_inv_first_crc_held: assert property (
          @(posedge clk) disable iff (rst) int'(spec_place) >= BEATS / 2 |->
          first_crc[b] == first_passed[b]
      );
    end
  end

endmodule

bind FlitRxView flit_rx_inv u_inv (
  .clk, .rst, .number_rst, .lost(u_fv.lost), .failed(dut.failed),
  .spec_place(u_fv.place),
  .sum_so_far(u_fv.sum_so_far), .first_passed(u_fv.first_passed),
  .retry_on, .in_step(u_fv.in_step),
  .nak_scheduled(u_fv.nak_scheduled), .expected(u_fv.expected),
  .count(u_fv.count), .has_first(u_fv.has_first),
  .would_take(u_fv.would_take), .models_agree(u_fv.models_agree),
  .part_bad(u_fv.part_bad),
  .header_passed(u_fv.header_passed), .format);
