// Checks the RX descrambler against the spec's scrambler. Its inputs are free,
// since the RX domain proves how they are driven (`assert_rxdom_lfsr_with_ctl`,
// `assert_rxdom_lfsr_word_inactive`, the LINKINIT and reader reseeds). The
// remote scrambles each data group with the next 8 bits of its lane's sequence
// and holds through idle groups. So this checker keeps the spec register per
// lane, steps it 8 UI per data group, and compares.

module MainbandRxDescrambler_checker
  import verif_cfg_pkg::*;
#(
  localparam int GROUPS = SER_RATIO / GROUP_UI
) (
  input logic clock,
  input logic reset,
  input logic [N_LANES*SER_RATIO-1:0] in_data,
  input logic [SER_RATIO-1:0] in_valid,
  input logic advance,
  input logic advance_word,
  input logic reset_lfsr,
  input logic [N_LANES*SER_RATIO-1:0] out_data,
  input logic [SER_RATIO-1:0] out_valid,
  input logic [N_LANES*SER_RATIO-1:0] lfsr_out,
  // Each lane's register, only to tie it to the spec's in the proof
  input logic [N_LANES*23-1:0] lfsr_state
);

  default clocking cb @(posedge clock); endclocking
  default disable iff (reset);

  // Seeds by logical lane number modulo 8
  localparam logic [22:0] SEED [8] = '{
    23'h1DBFBC, 23'h0607BB, 23'h1EC760, 23'h18C0DB,
    23'h010F12, 23'h19CFC9, 23'h0277CE, 23'h1BB807
  };

  // One UI of the spec's register, as in Lfsr_checker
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

  function automatic logic is_data(logic [SER_RATIO-1:0] v, int g);
    return v[GROUP_UI*g +: GROUP_UI] == 8'h0F;
  endfunction
  function automatic int unsigned data_before(logic [SER_RATIO-1:0] v,
                                              int g);
    int unsigned n;
    n = 0;
    for (int i = 0; i < g; i++)
      if (is_data(v, i)) n++;
    return n;
  endfunction

  // Groups the remote's scrambler has moved on by. Training steps a whole
  // word, as the pattern there has no idle groups.
  logic [$clog2(GROUPS+1)-1:0] steps;
  assign steps = advance_word ? GROUPS[$clog2(GROUPS+1)-1:0] :
                 advance ? data_before(in_valid, GROUPS) : '0;

  // Valid passes through
  assert_dsc_valid: assert property (out_valid == in_valid);

  for (genvar l = 0; l < N_LANES; l++) begin : g_lane
    // The spec register, seeded out of reset and on a reseed
    logic [22:0] m;
    logic [22:0] ui [SER_RATIO+1];
    logic [SER_RATIO-1:0] seq;
    assign ui[0] = m;
    for (genvar u = 0; u < SER_RATIO; u++) begin : g_ui
      assign ui[u+1] = spec_ui(ui[u]);
      assign seq[u] = ui[u][22];
    end
    always_ff @(posedge clock)
      if (reset || reset_lfsr) m <= SEED[l % 8];
      else m <= ui[GROUP_UI * steps];

    // The register keeps step with the spec's
    for (genvar b = 0; b < 23; b++) begin : g_state
      assert_dsc_state: assert property (lfsr_state[l*23 + b] == m[b]);
    end
    // The stream it shows is the spec's next UIs
    assert_dsc_stream: assert property (
      lfsr_out[l*SER_RATIO +: SER_RATIO] == seq);
    // Each data group is XORed with the next unused byte of the sequence
    for (genvar g = 0; g < GROUPS; g++) begin : g_grp
      assert_dsc_group: assert property (
        is_data(in_valid, g) |->
          out_data[l*SER_RATIO + GROUP_UI*g +: GROUP_UI] ==
            (in_data[l*SER_RATIO + GROUP_UI*g +: GROUP_UI] ^
             seq[GROUP_UI*data_before(in_valid, g) +: GROUP_UI]));
    end
  end

  // ==========================================================================
  // Covers
  // ==========================================================================
  // Data after an idle group in the word, and two steps in a row
  cover_dsc_gap: cover property (
    advance && !is_data(in_valid, 0) && is_data(in_valid, 1));
  cover_dsc_steps: cover property (
    advance && steps == 3 ##1 advance && steps == 2);
  cover_dsc_word: cover property (advance_word ##1 advance && steps != 0);

endmodule

bind MainbandRxDescrambler MainbandRxDescrambler_checker u_checker (
  .clock, .reset,
  .in_data({
    io_in_data_15, io_in_data_14, io_in_data_13, io_in_data_12, io_in_data_11,
    io_in_data_10, io_in_data_9, io_in_data_8, io_in_data_7, io_in_data_6,
    io_in_data_5, io_in_data_4, io_in_data_3, io_in_data_2, io_in_data_1,
    io_in_data_0
  }),
  .in_valid(io_in_valid), .advance(io_advance),
  .advance_word(io_advanceWord), .reset_lfsr(io_resetLfsr),
  .out_data({
    io_out_data_15, io_out_data_14, io_out_data_13, io_out_data_12,
    io_out_data_11, io_out_data_10, io_out_data_9, io_out_data_8,
    io_out_data_7, io_out_data_6, io_out_data_5, io_out_data_4, io_out_data_3,
    io_out_data_2, io_out_data_1, io_out_data_0
  }),
  .out_valid(io_out_valid),
  .lfsr_out({
    io_lfsrOutput_15, io_lfsrOutput_14, io_lfsrOutput_13, io_lfsrOutput_12,
    io_lfsrOutput_11, io_lfsrOutput_10, io_lfsrOutput_9, io_lfsrOutput_8,
    io_lfsrOutput_7, io_lfsrOutput_6, io_lfsrOutput_5, io_lfsrOutput_4,
    io_lfsrOutput_3, io_lfsrOutput_2, io_lfsrOutput_1, io_lfsrOutput_0
  }),
  .lfsr_state({
    lfsr_15.stateReg, lfsr_14.stateReg, lfsr_13.stateReg, lfsr_12.stateReg,
    lfsr_11.stateReg, lfsr_10.stateReg, lfsr_9.stateReg, lfsr_8.stateReg,
    lfsr_7.stateReg, lfsr_6.stateReg, lfsr_5.stateReg, lfsr_4.stateReg,
    lfsr_3.stateReg, lfsr_2.stateReg, lfsr_1.stateReg, lfsr.stateReg
  }));
