// Checks the reception of 68B flits from RDI. A model of the spec's receiver
// follows the stream. FDI has to receive each payload once, in the cycle that
// brings the last bytes of the flit.

module flit68b_rx_fv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
  import spec_retry_pkg::*;
#(
  localparam int CHUNK_BEATS = FLIT_BYTES / N_BYTES,
  localparam int SLOT_BYTES = 4,
  localparam int SLOT_W = $clog2(N_BYTES / SLOT_BYTES),
  localparam int LEAST_ZERO_BEATS = 2
) (
  input logic clk,
  input logic rst,
  input logic number_rst,
  input logic on,
  input logic open,
  input logic rdi_valid,
  input logic [8*N_BYTES-1:0] rdi_data,
  input logic rdi_error,
  input logic fdi_valid,
  input logic [8*N_BYTES-1:0] fdi_data,
  input logic fdi_error,
  input logic flit_error,
  input logic retry_on,
  input logic epoch,
  input logic record_valid,
  input logic record_hasAck,
  input logic record_isNak,
  input number_t record_number,
  input number_t record_good,
  input logic record_nak,
  input logic record_ackDue,
  input logic record_inStep,
  input logic record_epoch,
  input logic crc_error,
  input logic lost_place,
  input logic bad_number,

  // CRC check. Its two answers are proven in flit_68b_crc for any beats and
  // slots.
  input logic [8*N_BYTES-1:0] check_data,
  input logic check_accept,
  input logic [SLOT_W-1:0] check_start,
  input logic [SLOT_W-1:0] check_end,
  input logic check_restart,
  input logic wrong,
  input logic first_wrong
);

  default disable iff (rst);

  /////////////////
  // Environment //
  /////////////////
  // These settings change only with the gate shut, which holds this module in
  // reset
  assume_flit_68b_rx_settings_stable: assume property (##1 $stable({on, retry_on, epoch}));

  // New Link starts with the gate shut, and so does each entry to Active. The
  // reset by the gate may cut a flit.
  assume_flit_68b_rx_shut_during_number_reset: assume property (
      @(posedge clk) disable iff (1'b0) number_rst |-> !open
  );

  assume_flit_68b_rx_shut_in_reset: assume property (
      @(posedge clk) disable iff (1'b0) rst |-> !open
  );

  //////////////////////
  // Reference stream //
  //////////////////////
  logic lost, word;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) lost <= 1'b0;
    else if (flit_error || lost_place) lost <= 1'b1;
  end
  assign word = on && open && rdi_valid && !rdi_error && !lost;
  wire breaks = on && open && rdi_error && !lost;

  // Last beat, and the flit or pause that started in it
  logic [N_BYTES-1:0][7:0] last_beat;
  logic seen, began, pausing, doubt;
  logic [6:0] first_byte;
  logic [1:0] chunk_place;
  logic [2:0] zeros;
  logic [2*N_BYTES-1:0][7:0] both;
  assign both = {rdi_data, last_beat};

  logic takes, nak_next, in_step_next, is_duplicate, nak_scheduled, in_step;
  number_t expected, expected_next, count;

  function automatic logic is_bad_header(logic [15:0] h);
    return h[4] || h[15] || retry_on && h[14] ||
      !(h[7:6] inside {2'b00, 2'b01}) || !is_nop(h) && h[5] ||
      retry_on && command_of(h) == NO_COMMAND;
  endfunction

  // Explicit number that shows that no flit is missing
  function automatic logic is_expected(logic [15:0] h);
    return command_of(h) == EXPLICIT &&
      number_of(h) == (is_nop(h) ? previous(expected) : expected);
  endfunction

  // With Retry two of the four marks identify a pause, and without Retry the
  // first two do
  logic [15:0] header, first_header;
  logic [3:0] marks;
  logic is_pause;
  assign header = {both[first_byte + 1], both[first_byte]};
  assign first_header = both[1:0];
  assign marks = {header[4], header[15], header[14],
    command_of(header) == EXPLICIT && number_of(header) == ~count};
  assign is_pause =
    began && (retry_on ? $countones(marks) >= 2 : &marks[3:2]);

  // Receiver with a missing flit also searches for it at the start of each
  // beat
  wire ends = word && began && !is_pause;
  wire seeks = retry_on && (nak_scheduled || !in_step || doubt);
  wire sought = seeks && seen && !(began && !is_pause && first_byte == 0) &&
    !is_bad_header(first_header) && is_expected(first_header);
  wire found = word && sought && !first_wrong;

  wire stream_valid = ends && !wrong && !is_bad_header(header) &&
    !(sought && !is_nop(header)) && (!doubt || is_expected(header));
  wire flit_ends = retry_on && (ends || found || breaks);
  wire flit_valid = found || stream_valid;
  logic [15:0] flit_header;
  assign flit_header = found ? first_header : header;

  wire last_zero = zeros + 1 >= LEAST_ZERO_BEATS &&
    int'(chunk_place) == CHUNK_BEATS - 1;
  wire [6:0] next_byte = began && !is_pause ? first_byte + 7'(SLOT_BYTES) : '0;
  wire next_begins = !is_pause && !pausing && next_byte != 7'(N_BYTES);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {seen, began, pausing, doubt} <= '0;
      {first_byte, chunk_place, zeros, last_beat} <= '0;
    end else if (word) begin
      last_beat <= rdi_data;
      seen <= 1'b1;
      if (found) begin
        // Replay starts at a multiple of 256B, and this is its second beat
        {began, pausing, doubt} <= 3'b100;
        first_byte <= 7'(SLOT_BYTES);
        chunk_place <= 2'd2;
        zeros <= '0;
      end else begin
        began <= next_begins;
        first_byte <= next_begins ? next_byte : '0;
        chunk_place <= chunk_place + 1'b1;
        if (is_pause || pausing) begin
          pausing <= !last_zero;
          zeros <= last_zero ? '0 : zeros + 1'b1;
        end
        if (is_pause) doubt <= retry_on && (doubt || marks != '1);
        else if (ends && retry_on) doubt <= 1'b0;
      end
    end
  end

  retry_receive_model u_rules (
    .clk, .number_rst, .active_rst(rst), .flit_ends, .is_valid(flit_valid),
    .is_nop(is_nop(flit_header)), .command(command_of(flit_header)),
    .number(number_of(flit_header)), .takes, .nak_next, .in_step_next,
    .is_duplicate, .expected, .expected_next, .nak_scheduled, .count,
    .in_step);

  ///////////////
  // CRC check //
  ///////////////
  // The check receives every beat and the position of every flit
  assert_flit_68b_rx_check_beats: assert property (
      check_accept == word && (!word || check_data == rdi_data)
  );

  assert_flit_68b_rx_check_start: assert property (
      word && next_begins && !found |-> check_start == next_byte / SLOT_BYTES
  );

  assert_flit_68b_rx_check_end: assert property (
      ends |-> check_end == first_byte / SLOT_BYTES
  );

  assert_flit_68b_rx_check_restart: assert property (word |-> check_restart == found);

  ////////////////
  // FDI output //
  ////////////////
  // The output is valid in the cycle that brings the end of the flit, and never
  // for a repeated flit, a flit out of order or a wrong CRC
  wire gives = retry_on ? flit_ends && takes :
    stream_valid && !is_nop(header);

  assert_flit_68b_rx_output_valid_matches_reference: assert property (fdi_valid == gives);
  wire [6:0] payload_at = found ? 7'd2 : first_byte + 7'd2;
  for (genvar i = 0; i < N_BYTES; i++) begin : g_byte
    assert_flit_68b_rx_payload_bytes_in_order: assert property (
        fdi_valid |-> fdi_data[8*i +: 8] == both[payload_at + 7'(i)]
    );
  end

  assert_flit_68b_rx_output_error_matches_reference: assert property (fdi_error == breaks);

  ////////////////////////////
  // Search and doubt rules //
  ////////////////////////////
  // The missing flit is accepted wherever a beat starts with it
  assert_flit_68b_rx_stream_position_found_by_expected_header: assert property (
      word && seen && retry_on && (nak_scheduled || !in_step) &&
      !is_bad_header(first_header) && !is_nop(first_header) &&
      is_expected(first_header) && !(began && !is_pause && first_byte == 0) &&
      !first_wrong |-> fdi_valid && fdi_data == both[2 +: N_BYTES]
  );

  // After a doubtful pause only the expected flit is accepted
  assert_flit_68b_rx_output_in_doubt_only_with_expected_header: assert property (
      doubt && fdi_valid |-> is_expected(flit_header)
  );

  /////////////////////////
  // Error without Retry //
  /////////////////////////
  assert_flit_68b_rx_flit_error_matches_reference: assert property (flit_error ==
    (on && !retry_on && (breaks || ends && (wrong || is_bad_header(header)))));

  /////////////
  // Records //
  /////////////
  assert_flit_68b_rx_record: assert property (record_valid == flit_ends);

  assert_flit_68b_rx_record_receiver_state_matches: assert property (
      record_valid |-> record_good == previous(expected_next) &&
      record_nak == nak_next && record_inStep == in_step_next &&
      record_ackDue == (takes || is_duplicate) && record_epoch == epoch
  );

  assert_flit_68b_rx_record_ack: assert property (
      record_valid |-> record_hasAck == (flit_valid && in_step_next &&
        command_of(flit_header) inside {ACK, NAK} &&
        number_of(flit_header) != 0)
  );

  assert_flit_68b_rx_record_number: assert property (
      record_valid && record_hasAck |->
      record_number == number_of(flit_header) &&
      record_isNak == (command_of(flit_header) == NAK)
  );

  assert_flit_68b_rx_crc_error: assert property (
      crc_error == (retry_on && ends && !found && wrong)
  );

  assert_flit_68b_rx_lost_beat_reported: assert property (lost_place == (retry_on && breaks));

  assert_flit_68b_rx_bad_number: assert property (
      bad_number == (flit_ends && flit_valid && !is_nop(flit_header) &&
        command_of(flit_header) == EXPLICIT && number_of(flit_header) == 0)
  );

  ////////////
  // Covers //
  ////////////
  cover_flit_68b_rx_back_to_back_flits: cover property (fdi_valid ##1 fdi_valid);

  cover_flit_68b_rx_pause_after_full_beat: cover property (
      word && next_byte == 7'(N_BYTES) ##1 word ##1 fdi_valid
  );
  for (genvar q = 0; q < CHUNK_BEATS; q++) begin : g_pause_at
    cover_flit_68b_rx_pause: cover property (
        word && is_pause && int'(chunk_place) == (q + 1) % CHUNK_BEATS
        ##[1:$] word && !pausing ##1 fdi_valid
    );
  end

  cover_flit_68b_rx_found_payload: cover property (found && fdi_valid);

  cover_flit_68b_rx_found_nop: cover property (
      found && nak_scheduled && is_nop(first_header)
  );

  cover_flit_68b_rx_found_in_flit: cover property (found && ends && fdi_valid);

  cover_flit_68b_rx_doubt_over: cover property (doubt && fdi_valid);

  cover_flit_68b_rx_doubt_fails: cover property (
      doubt && ends && !wrong && !fdi_valid ##1 nak_scheduled
  );

  cover_flit_68b_rx_gate_cuts: cover property (began && !open ##[1:$] fdi_valid);

  cover_flit_68b_rx_no_retry: cover property (!retry_on && fdi_valid ##1 flit_error);

endmodule

bind Flit68RxView flit68b_rx_fv u_fv (
  .check_data(dut.check.io_data), .check_accept(dut.check.io_accept),
  .check_start(dut.check.io_startSlot), .check_end(dut.check.io_endSlot),
  .check_restart(dut.check.io_restart), .wrong(dut.check.io_wrong),
  .first_wrong(dut.check.io_firstWrong), .*);
