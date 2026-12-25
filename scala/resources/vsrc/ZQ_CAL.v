// Model of ZQ_CAL, the ZQ calibration macro. It holds replicas of the lane circuits whose
// impedance is calibrated, the references, and three strobed comparators:
//
//   TERM  external resistor (pad to VDDQ) -- pad -- termination replica (RES_ON_PAD) -- VSS
//         RES_ON_OUT: pad vs 1/2 VDDQ
//   PU    VDDQ -- pull-up replica (ENP) -- node -- termination copy (RES_ON_INT) -- VSS
//         ENP_OUT: node vs 11/18 VDDQ
//   PD    external resistor -- pad -- pull-down replica (ENN) -- VSS
//         ENN_OUT: pad vs 2/5 VDDQ
//
// The termination is binary weighted, 6 bits, with leg units 33/16/8/4/2/1 (a higher code is a
// lower resistance); the pull-up and pull-down are 9 segments each, one per bit. Every reference is
// a fraction of VDDQ, so the model works in units of VDDQ. Its resistances are round numbers of the
// right size, not a fit to any one part.
//
// Each comparator decides on the rising edge of CLK and holds its output until the next one.
// OUT = 1 when its + input is above its - input: with SWAP = 0 that is the node above its
// reference, with SWAP = 1 the two inputs are exchanged. A decision taken less than
// `SETTLE_MIN_PS` after a replica drive or SWAP changed reads x and prints an error: the node
// has not settled. `settle_errors` counts them, for a testbench to check.
//
// `IO_signal` is the ZQ bump. The model reads it as whether the external resistor is fitted:
// 1 fitted, 0 open. With nothing pulling the pad up it sits at VSS, and with nothing loading the
// pull-up's node that node sits at VDDQ.
//
// Plusargs: +ZQ_REXT=<ohm> (default 50), +ZQ_VOS_T/U/D=<fraction of VDDQ> comparator offsets
// (default 0), +ZQ_SCALE_T/U/D=<factor> scale the termination / pull-up / pull-down.
// +ZQ_FLOAT=<fraction of VDDQ>: a node that nothing conducts on floats there instead: the pad
// with no resistor, no termination leg and no pull-down segment on, and the pull-up's node with
// no load and no pull-up segment on. Which way a floating node goes is not known, so a test
// tries both.
//
// The supplies VDD, VDDQ and VSS are not ports here. The probe pins PULL_UP_Voltage and
// Vref1..3 are left out.
`timescale 1ps/1fs
module ZQ_CAL (
  input            CLK,
  input            SWAP,
  input      [5:0] RES_ON_PAD,
  input      [5:0] RES_ON_INT,
  input      [8:0] ENP,
  input      [8:0] ENN,
  output reg       RES_ON_OUT,
  output reg       ENP_OUT,
  output reg       ENN_OUT,
  input            IO_signal
);
  localparam real ROFF = 1.0e9;
  localparam real REF_T = 0.5, REF_U = 11.0 / 18.0, REF_D = 2.0 / 5.0;
  localparam real SETTLE_MIN_PS = 140000.0;

  real rext, vos_t, vos_u, vos_d, scale_t, scale_u, scale_d, v_float;
  reg floats;
  // Termination: R = RU_TERM / legs. Pull-up and pull-down: R = A + B / segments, the pull-down
  // rising with its own voltage by KV_PD per VDDQ.
  real RU_TERM, A_PU, B_PU, A_PD, B_PD, KV_PD;
  initial begin
    if (!$value$plusargs("ZQ_REXT=%f", rext)) rext = 50.0;
    if (!$value$plusargs("ZQ_VOS_T=%f", vos_t)) vos_t = 0.0;
    if (!$value$plusargs("ZQ_VOS_U=%f", vos_u)) vos_u = 0.0;
    if (!$value$plusargs("ZQ_VOS_D=%f", vos_d)) vos_d = 0.0;
    if (!$value$plusargs("ZQ_SCALE_T=%f", scale_t)) scale_t = 1.0;
    if (!$value$plusargs("ZQ_SCALE_U=%f", scale_u)) scale_u = 1.0;
    if (!$value$plusargs("ZQ_SCALE_D=%f", scale_d)) scale_d = 1.0;
    floats = 1'b0;
    if ($value$plusargs("ZQ_FLOAT=%f", v_float)) floats = 1'b1;
    RU_TERM = 2720.0 * scale_t;
    A_PU = 5.5 * scale_u;
    B_PU = 150.0 * scale_u;
    A_PD = 0.5 * scale_d;
    B_PD = 165.0 * scale_d;
    KV_PD = 0.15;
    RES_ON_OUT = 1'b0;
    ENP_OUT = 1'b0;
    ENN_OUT = 1'b0;
  end

  function automatic integer legs(input [5:0] c);
    legs = 33 * c[5] + 16 * c[4] + 8 * c[3] + 4 * c[2] + 2 * c[1] + c[0];
  endfunction
  function automatic integer ones(input [8:0] e);
    integer i;
    begin
      ones = 0;
      for (i = 0; i < 9; i = i + 1) ones = ones + e[i];
    end
  endfunction

  // The two nodes, from the drives as they stand.
  real v_pad, v_int, r_term, r_pu, r_load, r_pd, g;
  integer it;
  always @* begin
    r_term = legs(RES_ON_PAD) == 0 ? ROFF : RU_TERM / legs(RES_ON_PAD);
    r_load = legs(RES_ON_INT) == 0 ? ROFF : RU_TERM / legs(RES_ON_INT);
    r_pu = ones(ENP) == 0 ? ROFF : A_PU + B_PU / ones(ENP);
    // The pull-up's node: a divider, or VDDQ with nothing loading it.
    v_int = r_load >= ROFF ? 1.0 : r_load / (r_pu + r_load);
    if (floats && r_load >= ROFF && r_pu >= ROFF) v_int = v_float;
    // The pad: the external resistor against the termination and the pull-down, which depends on
    // its own voltage, so iterate. VSS with no resistor.
    if (!IO_signal) begin
      v_pad = (floats && r_term >= ROFF && ones(ENN) == 0) ? v_float : 0.0;
    end else begin
      v_pad = 1.0;
      for (it = 0; it < 20; it = it + 1) begin
        r_pd = ones(ENN) == 0 ? ROFF : (A_PD + B_PD / ones(ENN)) * (1.0 + KV_PD * v_pad);
        g = 1.0 / r_term + 1.0 / r_pd;
        v_pad = (1.0 / g) / (rext + 1.0 / g);
      end
    end
  end

  // When the drives last changed, and the decisions taken too soon after.
  realtime t_drive = 0.0;
  integer settle_errors = 0;
  always @(RES_ON_PAD or RES_ON_INT or ENP or ENN or SWAP or IO_signal) t_drive = $realtime;

  function automatic reg decide(input real node, input real ref_, input reg swap, input real vos);
    decide = (swap ? ref_ - node : node - ref_) > vos;
  endfunction

  always @(posedge CLK) begin
    if ($realtime - t_drive < SETTLE_MIN_PS) begin
      $display("ERROR: %m strobed %0.1f ns after its drives changed (needs %0.1f ns)",
               ($realtime - t_drive) / 1000.0, SETTLE_MIN_PS / 1000.0);
      settle_errors = settle_errors + 1;
      RES_ON_OUT <= 1'bx;
      ENP_OUT <= 1'bx;
      ENN_OUT <= 1'bx;
    end else begin
      RES_ON_OUT <= decide(v_pad, REF_T, SWAP, vos_t);
      ENP_OUT <= decide(v_int, REF_U, SWAP, vos_u);
      ENN_OUT <= decide(v_pad, REF_D, SWAP, vos_d);
    end
  end
endmodule
