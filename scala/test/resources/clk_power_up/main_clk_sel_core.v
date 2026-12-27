// Test copy of scala/resources/vsrc/main_clk_sel_core.v, the cell's model,
// for benches that set the main clock dividers' power-up states
// (`DivPowerUp` in ControllerTwoDieSpec.scala). The cell's dividers have no
// reset, so on silicon each powers up in any state; the model starts them all
// at 0. Here, plusargs pick the TX quadrature dividers' start:
//   +mcs_q4_<die>=k  the quadrature /4 counter k states (main clock periods)
//                    ahead of the TX data /4, k = 0 to 3
//   +mcs_q2_<die>=k  the quadrature /2, k = 0 or 1
// where <die> is dieA or dieB if the instance's path holds that name, else
// die. Without them this is that model. Nothing else differs.
//
// Selects the UCIe main clock (PLL12, PLL8, X2 or bypass) and divides it into the TX data clock TxClk and the phase-rotatable quadrature clock TxClkQ.
module main_clk_sel_core #(
  parameter real DBL_LOW_PS = 31.0,  // X2 output low pulse
  parameter real DBL_SKEW_PS = 0.7,  // X2 period alternation, +/-
  parameter integer DCC_EN = 1,       // 0: the PLL clocks pass with their own duty
  parameter real DCC_RESIDUAL = -0.05, // output duty error / input duty error
  parameter real DCC_OFS = 0.01,      // settled output duty offset
  parameter real DCC_DELAY_PS = 25.0, // input to output, at 50 % input duty
  parameter real DCC_START_PS = 400.0, // output held at rest after the first input edge
  parameter real DCC_FAST_OFS = 1.1,  // start-up duty offset, fast part
  parameter real DCC_FAST_TAU_PS = 350.0,
  parameter real DCC_SLOW_OFS = -0.14, // start-up duty offset, slow part
  parameter real DCC_SLOW_TAU_PS = 1800.0,
  parameter real DCC_STOP_PS = 900.0, // input stopped this long: output back to rest (high)
  parameter real DCC_IDLE_PS = 2500.0, // input stopped this long: the next start settles again
  parameter real DCC_MIN_PULSE_PS = 8.0 // narrower pulses do not come out
) (
  input PLLclk_8G,
  input PLLclk_12G,
  input clk_bypass,
  input [1:0] mainClkSel,
  input [1:0] TxClkSel,
  input [1:0] TxClkQSel,
  input TxClkQDiv2PhaseSel,
  input TxClkQDiv2PhaseS2DSel,
  input TxClkQDiv2PhaseS2DSel_B,
  input [1:0] TxClkQDiv4PhaseSel,
  input TxClkQDiv4PhaseS2DSel,
  input TxClkQDiv4PhaseS2DSel_B,
  output TxClk,
  output TxClkQ
);
  // The X2 pulse is a few picoseconds long, well below the 100 ps precision
  // some harnesses compile with by default, so the module sets its own unit
  // and precision. Declared here rather than with `timescale, which would
  // carry over into every file compiled after this one.
  timeunit 1ps;
  timeprecision 1fs;

  // ---- X2 multiplier (clk_doubler) ----
  // Its output, `clk_16G`, sits high and drops low for DBL_LOW_PS on every
  // PLL8 edge, rising and falling: two cycles for each of PLL8's. The pulses
  // from falling edges come DBL_SKEW_PS later than the half period, so the
  // periods alternate T/2 + skew, T/2 - skew. At 8 GHz, roughly 63.2 / 61.8 ps
  // periods with 31 ps low pulses, so TxClk at /1 is about 49.6 % high.
  // DBL_LOW_PS 31.25 and DBL_SKEW_PS 0 give an ideal doubler at 8 GHz.
  reg x2 = 1'b1;
  always @(PLLclk_8G) begin
    if (PLLclk_8G === 1'b0) #(DBL_SKEW_PS);
    x2 = 1'b0;
    #(DBL_LOW_PS) x2 = 1'b1;
  end

  // ---- UCIe main clock mux ----
  // `clk_pre` is the selected source before the duty-cycle corrector; the
  // dividers run on it. `clk_main`, which TxClk and TxClkQ take at /1, is the
  // corrector's output for the PLLs and `clk_pre` otherwise: the bypass skips
  // the corrector, which does not work at low frequencies, and the X2 model's
  // pulse shape is already what comes out after it.
  wire clk_pll = (mainClkSel == 2'd0) ? PLLclk_12G : PLLclk_8G;
  wire clk_pre = (mainClkSel == 2'd0) ? PLLclk_12G :
                 (mainClkSel == 2'd1) ? PLLclk_8G :
                 (mainClkSel == 2'd2) ? ~x2 : clk_bypass;

  // ---- Duty-cycle corrector (two self-biased, AC-coupled inverters) ----
  // Fitted to post-layout simulation of the tile at 12 GHz, /1, typical corner.
  // Each output pulse is centred where the input pulse was, DCC_DELAY_PS
  // later. Its duty is 50 % + DCC_OFS plus DCC_RESIDUAL times the input's duty
  // error, from the last input period and high time.
  // Start-up: the output stays at rest (high) for DCC_START_PS after the first
  // input edge, then starts with a high duty that settles as
  // DCC_FAST_OFS * exp(-t / DCC_FAST_TAU_PS) + DCC_SLOW_OFS * exp(-t / DCC_SLOW_TAU_PS):
  // about 70 % on the first pulse, 47 % at 1-2 ns, within 1 % after about 5 ns.
  // A pulse narrower than DCC_MIN_PULSE_PS (high or low) does not come out.
  // Stop: DCC_STOP_PS after the last input edge the output makes one late
  // edge back to rest (high). After DCC_IDLE_PS without an input edge the
  // stages are back at rest and the next start settles again.
  // Bookkeeping in real time, updated in place on the input's edges: blocking
  // assignments on purpose.
  /* verilator lint_off BLKSEQ */
  real pll_rise, pll_t, pll_hi, pll_edge, dcc_t0;
  reg dcc;
  initial begin
    pll_rise = -1.0;
    pll_t = 0.0;
    pll_hi = 0.0;
    pll_edge = -1.0e30;
    dcc_t0 = 0.0;
    dcc = 1'b1;
  end
  always @(negedge clk_pll) begin
    if (pll_rise >= 0.0) pll_hi = $realtime - pll_rise;
    pll_edge = $realtime;
  end
  always @(posedge clk_pll) begin
    real hi_o, sh, ofs, t;
    if ($realtime - pll_edge > DCC_IDLE_PS) begin  // starting from rest
      dcc_t0 = $realtime;
      pll_rise = -1.0;
      pll_t = 0.0;
      pll_hi = 0.0;
    end
    pll_edge = $realtime;
    if (pll_rise >= 0.0) pll_t = $realtime - pll_rise;
    pll_rise = $realtime;
    t = $realtime - dcc_t0;
    if (pll_t > 0.0 && pll_hi > 0.0 && pll_hi < pll_t && t >= DCC_START_PS) begin
      ofs = DCC_OFS + DCC_FAST_OFS * $exp(-t / DCC_FAST_TAU_PS) +
            DCC_SLOW_OFS * $exp(-t / DCC_SLOW_TAU_PS);
      hi_o = (DCC_EN != 0) ? pll_t * (0.5 + DCC_RESIDUAL * (pll_hi / pll_t - 0.5) + ofs)
                           : pll_hi;
      sh = DCC_DELAY_PS + (pll_hi - hi_o) / 2.0;
      if (sh < 0.0) sh = 0.0;
      /* verilator lint_off ZERODLY */
      if (hi_o >= pll_t - DCC_MIN_PULSE_PS) begin
        dcc <= #(sh) 1'b1;               // low pulse too narrow: stays high
      end else if (hi_o > DCC_MIN_PULSE_PS) begin
        dcc <= #(sh) 1'b1;
        dcc <= #(sh + hi_o) 1'b0;
      end else begin
        dcc <= #(sh) 1'b0;               // high pulse too narrow: stays low
      end
      /* verilator lint_on ZERODLY */
    end
  end
  // Input stopped: one late edge back to rest, high. Wakes once per
  // DCC_STOP_PS or so while the input runs.
  always begin
    @(negedge clk_pll);
    /* verilator lint_off ZERODLY */
    do #(DCC_STOP_PS - ($realtime - pll_edge));
    while ($realtime - pll_edge < DCC_STOP_PS - 0.001);
    /* verilator lint_on ZERODLY */
    dcc = 1'b1;
  end
  /* verilator lint_on BLKSEQ */
  wire clk_main = (mainClkSel[1] == 1'b0) ? dcc : clk_pre;

  // A real flop with no reset powers up 0 or 1, so each divider flop reads an
  // X on its own output as 0. Otherwise an X clock edge at time 0 would stick
  // in an X-propagation run, since a divider never leaves X by itself.
  function automatic hi(input v);
    hi = (v === 1'b1);
  endfunction

  // ---- TX data dividers, on the main clock's falling edges, before the
  // duty-cycle corrector ----
  // The /4's Johnson counter is {Q1, Q0}: Q0 takes !Q1 and Q1 takes Q0, so Q1
  // is Q0 a main clock period later.
  reg data_d2 = 1'b0;
  reg [1:0] data_d4 = 2'b00;
  always @(negedge clk_pre) begin
    data_d2 <= !hi(data_d2);
    data_d4 <= {hi(data_d4[0]), !hi(data_d4[1])};
  end

  // ---- Power-up states (test copy only) ----
  function automatic string die_tag();
    string m;
    m = $sformatf("%m");
    for (int i = 0; i + 4 <= m.len(); i++) begin
      if (m.substr(i, i + 3) == "dieA") return "dieA";
      if (m.substr(i, i + 3) == "dieB") return "dieB";
    end
    return "die";
  endfunction
  function automatic int power_up(input string name);
    int k;
    if (!$value$plusargs({name, "_", die_tag(), "=%d"}, k)) k = 0;
    return k;
  endfunction
  // The /4's states in the order it counts: 00, 01, 11, 10.
  function automatic [1:0] johnson(input int k);
    case (k & 3)
      0: johnson = 2'b00;
      1: johnson = 2'b01;
      2: johnson = 2'b11;
      default: johnson = 2'b10;
    endcase
  endfunction

  // ---- TX quadrature dividers, on whichever edge `S2DSel` picks ----
  wire q2_clk = TxClkQDiv2PhaseS2DSel ? ~clk_pre : clk_pre;
  wire q4_clk = TxClkQDiv4PhaseS2DSel ? ~clk_pre : clk_pre;
  reg q_d2 = power_up("mcs_q2") & 1;
  reg [1:0] q_d4 = johnson(power_up("mcs_q4"));
  initial $display("main_clk_sel_core %m: quadrature dividers power up /4 %0d, /2 %0d states ahead",
                   power_up("mcs_q4") & 3, power_up("mcs_q2") & 1);
  always @(posedge q2_clk) q_d2 <= !hi(q_d2);
  always @(posedge q4_clk) q_d4 <= {hi(q_d4[0]), !hi(q_d4[1])};

  // The rotate selects: the /2's output or its complement, a period later;
  // the /4's Q0, Q1, !Q0 or !Q1, each a period after the one before.
  wire q_div2 = TxClkQDiv2PhaseSel ? ~q_d2 : q_d2;
  wire q_div4 = (TxClkQDiv4PhaseSel == 2'd0) ? q_d4[0] :
                (TxClkQDiv4PhaseSel == 2'd1) ? q_d4[1] :
                (TxClkQDiv4PhaseSel == 2'd2) ? ~q_d4[0] : ~q_d4[1];

  // ---- Checks ----
  // At start-up (the pins may be tied, and never change) and on any change.
  task automatic check_s2d;
    if (!$isunknown({TxClkQDiv2PhaseS2DSel, TxClkQDiv2PhaseS2DSel_B}))
      assert (TxClkQDiv2PhaseS2DSel_B == ~TxClkQDiv2PhaseS2DSel)
      else $error("main_clk_sel_core: TxClkQDiv2PhaseS2DSel_B %b is not ~TxClkQDiv2PhaseS2DSel %b",
                  TxClkQDiv2PhaseS2DSel_B, TxClkQDiv2PhaseS2DSel);
    if (!$isunknown({TxClkQDiv4PhaseS2DSel, TxClkQDiv4PhaseS2DSel_B}))
      assert (TxClkQDiv4PhaseS2DSel_B == ~TxClkQDiv4PhaseS2DSel)
      else $error("main_clk_sel_core: TxClkQDiv4PhaseS2DSel_B %b is not ~TxClkQDiv4PhaseS2DSel %b",
                  TxClkQDiv4PhaseS2DSel_B, TxClkQDiv4PhaseS2DSel);
  endtask
  initial begin
    #1;
    check_s2d;
  end
  always @(TxClkQDiv2PhaseS2DSel or TxClkQDiv2PhaseS2DSel_B or
           TxClkQDiv4PhaseS2DSel or TxClkQDiv4PhaseS2DSel_B) begin
    #1;
    check_s2d;
  end

  // Main clock periods; `fast_n` counts those in a row shorter than 1/13 GHz,
  // so a short period from switching the source mux does not count.
  real main_last = -1.0;
  real main_period = 0.0;
  integer fast_n = 0;
  always @(posedge clk_main) begin
    if (main_last >= 0.0) main_period = $realtime - main_last;
    main_last = $realtime;
    fast_n = (main_period > 0.0 && main_period < 1.0e6 / 13.0e3) ? fast_n + 1 : 0;
  end
  wire uses_div = (TxClkSel == 2'd0) || (TxClkSel == 2'd3) ||
                  (TxClkQSel == 2'd0) || (TxClkQSel == 2'd3);
  bit warned_fast = 1'b0;
  always @(posedge clk_main) begin
    if (uses_div && fast_n >= 4 && !warned_fast) begin
      warned_fast = 1'b1;
      $warning("main_clk_sel_core: /2 or /4 selected from a %.2f GHz main clock; the post-layout dividers fail above about 13 GHz; this model is ideal",
               1.0e3 / main_period);
    end
  end

  assign TxClk = (TxClkSel == 2'd0) ? data_d2 :
                 (TxClkSel == 2'd1) ? clk_main :
                 (TxClkSel == 2'd2) ? 1'b0 : data_d4[0];
  assign TxClkQ = (TxClkQSel == 2'd0) ? q_div2 :
                  (TxClkQSel == 2'd1) ? clk_main :
                  (TxClkQSel == 2'd2) ? 1'b0 : q_div4;
endmodule
