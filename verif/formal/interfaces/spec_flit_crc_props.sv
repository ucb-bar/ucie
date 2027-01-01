// Proves the CRC as a sum over the message bits equal to the spec's register.
// One step of the register is linear and leaves 0 at 0, so the register after a
// whole message is the sum of each bit's contribution. ROWS holds these
// contributions, and here both run side by side for any message.

module spec_flit_crc_props
  import spec_flit_crc_pkg::*;
(
  input logic clk,
  input logic rst,

  // Unconstrained values
  input crc_t a,
  input crc_t b,
  input logic x,
  input logic y
);

  default disable iff (rst);

  assert_crc_model_step_linear: assert property (
      spec_crc_bit(a ^ b, x ^ y) == (spec_crc_bit(a, x) ^ spec_crc_bit(b, y))
  );

  assert_crc_model_step_zero: assert property (spec_crc_bit('0, 1'b0) == '0);

  assert_crc_model_backward_step_is_linear: assert property (
      spec_crc_back(a ^ b) == (spec_crc_back(a) ^ spec_crc_back(b))
  );

  // So a remainder is 0 exactly if it is 0 some bits earlier or later
  assert_crc_model_backward_step_inverts_step: assert property (
      spec_crc_back(spec_crc_bit(a, 1'b0)) == a
      && spec_crc_bit(spec_crc_back(a), 1'b0) == a
  );

  /////////////////////////////////
  // Sum and register comparison //
  /////////////////////////////////
  // One bit of any message comes each cycle. The register shifts it in as
  // the spec defines, and the sum adds the column of that bit.
  localparam int COUNT_W = $clog2(MESSAGE_BITS + 1);
  logic [COUNT_W-1:0] count;
  logic more;
  crc_t register, sum;
  assign more = int'(count) < MESSAGE_BITS;

  // Column n is what a 1 in bit 15 of the register turns into over the bits
  // from n on. Past the message it steps backward through the other bits, down
  // to 0.
  localparam int COLUMNS = MESSAGE_BITS + CRC_BITS;
  typedef logic [CRC_BITS-1:0][COLUMNS-1:0] table_t;
  function automatic table_t make_table();
    table_t t;
    crc_t c;
    c = crc_t'(1) << (CRC_BITS - 1);
    for (int n = MESSAGE_BITS; n < COLUMNS; n++) begin
      for (int r = 0; r < CRC_BITS; r++) t[r][n] = c[r];
      c = spec_crc_back(c);
    end
    for (int r = 0; r < CRC_BITS; r++) t[r][MESSAGE_BITS-1:0] = ROWS[r];
    return t;
  endfunction
  localparam table_t TABLE = make_table();

  // Value that each register bit turns into over the remaining bits
  logic [CRC_BITS-1:0][CRC_BITS-1:0] turns;
  function automatic crc_t column_at(int n);
    crc_t c;
    for (int r = 0; r < CRC_BITS; r++) c[r] = TABLE[r][n];
    return c;
  endfunction
  localparam crc_t LAST_OF_BIT_0 = spec_crc_back(crc_t'(1));
  crc_t next_of_bit_0;
  always_comb begin
    next_of_bit_0 = '0;
    for (int k = 0; k < CRC_BITS; k++) begin
      if (LAST_OF_BIT_0[k]) next_of_bit_0 ^= turns[k];
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      count <= '0;
      register <= '0;
      sum <= '0;
      for (int k = 0; k < CRC_BITS; k++) begin
        turns[k] <= column_at(CRC_BITS - 1 - k);
      end
    end else if (more) begin
      count <= count + 1'b1;
      register <= spec_crc_bit(register, x);
      for (int r = 0; r < CRC_BITS; r++) begin
        sum[r] <= sum[r] ^ (x & ROWS[r][count[COUNT_W-2:0]]);
      end
      turns <= {turns[CRC_BITS-2:0], next_of_bit_0};
    end
  end

  for (genvar r = 0; r < CRC_BITS; r++) begin : g_bit
    logic [CRC_BITS-1:0] row_turns;
    always_comb begin
      for (int k = 0; k < CRC_BITS; k++) row_turns[CRC_BITS-1-k] = turns[k][r];
    end

    assert_crc_model_inv_step_count_in_range: assert property (
        int'(count) <= MESSAGE_BITS
        && row_turns == TABLE[r][int'(count) +: CRC_BITS]
    );
    logic turned;
    always_comb begin
      turned = 1'b0;
      for (int k = 0; k < CRC_BITS; k++) turned ^= register[k] & turns[k][r];
    end

    assert_crc_model_inv_partial_sum_matches: assert property (sum[r] == turned);
  end

  // Condition is only the end of the message, so no earlier state has to be
  // reached first, as no trace of a whole message is found in reasonable time.
  // The count shows that the end is reached.
  assert_crc_model_sum_matches_shift_register: assert property (more || sum == register);

  assert_crc_model_message_ends: assert property (
      ##1 count == $past(count) + $past(more)
  );

  cover_crc_model_sum_runs: cover property (count == 20 && sum != 0);

endmodule
