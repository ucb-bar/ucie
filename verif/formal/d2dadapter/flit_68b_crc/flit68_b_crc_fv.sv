// Checks the CRC of a 68B flit against the shift register of the spec, for the
// generated CRC and for the check at every position on the Link

module flit68_b_crc_fv
  import verif_cfg_pkg::*;
  import spec_flit_crc_pkg::*;
#(
  localparam int FLIT_MESSAGE = 66,
  localparam int SLOT_BYTES = 4,
  localparam int SLOTS = N_BYTES / SLOT_BYTES
) (
  input logic clk,
  input logic rst,
  input logic [8*FLIT_MESSAGE-1:0] message,
  input logic [15:0] message_crc,
  input logic [8*N_BYTES-1:0] data,
  input logic accept,
  input logic [$clog2(SLOTS)-1:0] start_slot,
  input logic [$clog2(SLOTS)-1:0] end_slot,
  input logic wrong,
  input logic restart,
  input logic first_wrong,
  input logic [15:0] start_part
);

  default disable iff (rst);

  //////////////////
  // Transmit CRC //
  //////////////////
  logic [15:0] spec_message_crc;
  assign spec_message_crc =
    spec_crc(message_t'(message), bytes_from_to(0, FLIT_MESSAGE));
  for (genvar b = 0; b < 16; b++) begin : g_bit
    assert_flit_68b_crc_message_crc_matches_spec: assert property (
        message_crc[b] == spec_message_crc[b]
    );
  end

  /////////////////
  // Receive CRC //
  /////////////////
  // A flit starts at some slot of one beat and ends at the same slot of the
  // next beat, as it is one slot longer than a beat
  logic seen;
  logic [$clog2(SLOTS)-1:0] started;
  logic [N_BYTES-1:0][7:0] last_beat;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) seen <= 1'b0;
    else if (accept) seen <= 1'b1;
  end
  always_ff @(posedge clk) begin
    if (accept) begin
      started <= restart ? 1 : start_slot;
      last_beat <= data;
    end
  end

  assume_flit_68b_crc_check_ends_at_start_position: assume property (
      seen |-> end_slot == started
  );

  logic [2*N_BYTES-1:0][7:0] both;
  assign both = {data, last_beat};

  // Message that starts later in the two beats has fewer zeros after it. The
  // received CRC is therefore stepped back by the same number of bits, and then
  // both are right or wrong exactly as at the start (spec_flit_crc_props). The
  // step back is linear too, so it is one row of CRC bits for each bit.
  typedef logic [CRC_BITS-1:0][CRC_BITS-1:0] back_t;
  function automatic back_t rows_back(int bits);
    back_t rows;
    crc_t c;
    for (int i = 0; i < CRC_BITS; i++) begin
      c = crc_t'(1) << i;
      for (int n = 0; n < bits; n++) c = spec_crc_back(c);
      for (int r = 0; r < CRC_BITS; r++) rows[r][i] = c[r];
    end
    return rows;
  endfunction

  for (genvar s = 0; s < SLOTS; s++) begin : g_slot
    localparam int FIRST = s * SLOT_BYTES;
    localparam back_t BACK = rows_back(8 * FIRST);
    crc_t came, came_back;
    assign came = both[FIRST + FLIT_MESSAGE +: 2];
    always_comb begin
      for (int r = 0; r < CRC_BITS; r++) came_back[r] = ^(came & BACK[r]);
    end
    logic spec_wrong;
    assign spec_wrong = came_back !=
      spec_crc(both, bytes_from_to(FIRST, FIRST + FLIT_MESSAGE));

    assert_flit_68b_crc_wrong_crc_detected: assert property (
        seen && started == s |-> wrong == spec_wrong
    );

    cover_flit_68b_crc_good: cover property (
        seen && started == s && !wrong && came != 0
    );

    cover_flit_68b_crc_bad: cover property (seen && started == s && wrong);
  end

  // Flit that starts with the first beat, for any slots
  crc_t first_crc;
  assign first_crc = spec_crc(both, bytes_from_to(0, FLIT_MESSAGE));

  assert_flit_68b_crc_wrong_first_crc_detected: assert property (
      seen |-> first_wrong == (both[FLIT_MESSAGE +: 2] != first_crc)
  );

  cover_flit_68b_crc_first_good: cover property (
      seen && started != 0 && !first_wrong && first_crc != 0
  );

  cover_flit_68b_crc_restart: cover property (
      accept && restart ##1 seen && !wrong && both[4 +: 2] != 0
  );

  cover_flit_68b_crc_stalled: cover property (seen && !accept ##1 accept);

  spec_flit_crc_props u_spec (
    .clk, .rst, .a(message[15:0]), .b(message[31:16]), .x(message[32]),
    .y(message[33]));

endmodule

bind Flit68BCrcView flit68_b_crc_fv u_fv (.*);
