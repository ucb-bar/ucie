// Selects the UCIe main clock (PLL12, PLL8, X2 or bypass) and divides it into the TX data clock TxClk and the phase-rotatable quadrature clock TxClkQ.
module main_clk_sel_core #(
  parameter real DBL_LOW_PS = 20.0,  // X2 output low pulse
  parameter real DBL_SKEW_PS = 4.0   // X2 period alternation, +/-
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
  // periods alternate T/2 + skew, T/2 - skew. At 8 GHz, roughly
  // 66.5 / 58.5 ps periods with 20 ps low pulses, so about 68 % high. (Which edge's pulse is the late one is not recorded; the falling
  // edge's here.) DBL_LOW_PS 31.25 and DBL_SKEW_PS 0 give an ideal doubler at
  // 8 GHz.
  reg x2 = 1'b1;
  always @(PLLclk_8G) begin
    if (PLLclk_8G === 1'b0) #(DBL_SKEW_PS);
    x2 = 1'b0;
    #(DBL_LOW_PS) x2 = 1'b1;
  end

  // ---- UCIe main clock mux ----
  wire clk_main = (mainClkSel == 2'd0) ? PLLclk_12G :
                  (mainClkSel == 2'd1) ? PLLclk_8G :
                  (mainClkSel == 2'd2) ? ~x2 : clk_bypass;

  // A real flop with no reset powers up 0 or 1, so each divider flop reads an
  // X on its own output as 0. Otherwise an X clock edge at time 0 would stick
  // in an X-propagation run, since a divider never leaves X by itself.
  function automatic hi(input v);
    hi = (v === 1'b1);
  endfunction

  // ---- TX data dividers, on the main clock's falling edges ----
  // The /4's Johnson counter is {Q1, Q0}: Q0 takes !Q1 and Q1 takes Q0, so Q1
  // is Q0 a main clock period later.
  reg data_d2 = 1'b0;
  reg [1:0] data_d4 = 2'b00;
  always @(negedge clk_main) begin
    data_d2 <= !hi(data_d2);
    data_d4 <= {hi(data_d4[0]), !hi(data_d4[1])};
  end

  // ---- TX quadrature dividers, on whichever edge `S2DSel` picks ----
  wire q2_clk = TxClkQDiv2PhaseS2DSel ? ~clk_main : clk_main;
  wire q4_clk = TxClkQDiv4PhaseS2DSel ? ~clk_main : clk_main;
  reg q_d2 = 1'b0;
  reg [1:0] q_d4 = 2'b00;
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
  bit warned_x2 = 1'b0;
  bit warned_fast = 1'b0;
  always @(posedge clk_main) begin
    if (mainClkSel == 2'd2 && !warned_x2) begin
      warned_x2 = 1'b1;
      $warning("main_clk_sel_core: the X2 source (mainClkSel 10) drops pulses in the post-layout cell; this model is ideal");
    end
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
