// Scrambler as the spec draws it, shared by every checker that needs one

package spec_lfsr_pkg;

  // Seeds by logical lane number modulo 8
  localparam logic [22:0] SEED [8] = '{
    23'h1DBFBC, 23'h0607BB, 23'h1EC760, 23'h18C0DB,
    23'h010F12, 23'h19CFC9, 23'h0277CE, 23'h1BB807
  };

  // One UI of the register. D22 shifts out and feeds back into D0 and the XORs
  // before D2, D5, D8, D16 and D21, the terms of G(X) below X23.
  function automatic logic [22:0] spec_ui(logic [22:0] d);
    logic [22:0] n;
    n = {d[21:0], d[22]};
    n[2] ^= d[22];
    n[5] ^= d[22];
    n[8] ^= d[22];
    n[16] ^= d[22];
    n[21] ^= d[22];
    return n;
  endfunction

endpackage
