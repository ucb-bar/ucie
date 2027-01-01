// CRC as the spec draws it, a register that takes one bit of the message at
// a time, byte 0 first and bit 0 of each byte first. The rules use the
// equivalent form as a sum over the message bits, which spec_flit_crc_props
// proves equal to it.

package spec_flit_crc_pkg;

  localparam int CRC_BITS = 16;
  localparam int MESSAGE_BYTES = 128;
  localparam int MESSAGE_BITS = 8 * MESSAGE_BYTES;
  typedef logic [CRC_BITS-1:0] crc_t;
  typedef logic [MESSAGE_BITS-1:0] message_t;

  // C15 and the message bit feed C0 and the XORs ahead of C2 and C15
  function automatic crc_t spec_crc_bit(crc_t c, logic b);
    logic feedback;
    crc_t n;
    feedback = c[15] ^ b;
    n = {c[14:0], feedback};
    n[2] ^= feedback;
    n[15] ^= feedback;
    return n;
  endfunction

  // Register before a message bit of 0
  function automatic crc_t spec_crc_back(crc_t c);
    crc_t n;
    n = c;
    n[2] ^= c[0];
    n[15] ^= c[0];
    return {c[0], n[15:1]};
  endfunction

  // Register contribution of each message bit alone, as one row of message
  // bits for each bit of the CRC. Only zeros follow the bit.
  typedef logic [CRC_BITS-1:0][MESSAGE_BITS-1:0] rows_t;
  function automatic rows_t spec_crc_rows();
    rows_t rows;
    crc_t c;
    c = spec_crc_bit('0, 1'b1);
    for (int i = MESSAGE_BITS - 1; i >= 0; i--) begin
      for (int r = 0; r < CRC_BITS; r++) rows[r][i] = c[r];
      c = spec_crc_bit(c, 1'b0);
    end
    return rows;
  endfunction
  localparam rows_t ROWS = spec_crc_rows();

  // CRC of a message. Only the pairs of bytes in `keep` count, and the rest
  // are zeros, like the bytes after a shorter message.
  localparam int PAIRS = MESSAGE_BYTES / 2;
  typedef logic [PAIRS-1:0] pairs_t;
  function automatic crc_t spec_crc(message_t message, pairs_t keep);
    crc_t c;
    pairs_t sums;
    for (int r = 0; r < CRC_BITS; r++) begin
      for (int p = 0; p < PAIRS; p++) begin
        sums[p] = ^(message[16*p +: 16] & ROWS[r][16*p +: 16]) & keep[p];
      end
      c[r] = ^sums;
    end
    return c;
  endfunction

  // Pairs of message bytes from `from` up to the one ahead of `to`
  function automatic pairs_t bytes_from_to(int from, int to);
    pairs_t keep;
    for (int p = 0; p < PAIRS; p++) keep[p] = 2 * p >= from && 2 * p < to;
    return keep;
  endfunction

endpackage
