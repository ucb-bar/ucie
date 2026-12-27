package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils

/** The clock tree fault model: `test/resources/clk_tree_faults`, compiled in
  * place of the behavioral lane clock network. A bench takes whole pulses away
  * from one leaf of a die's tree (`clk_tree_faults_pkg::lose[die][leaf]`), so
  * the divider behind it ends up that many input clock periods behind every
  * other one, as a runt some dividers count and others don't, or a divider that
  * misses an edge, would leave it on silicon.
  */
object ClkTreeFaults {
  val dir = Utils.root / "test" / "resources" / "clk_tree_faults"

  val swapModels =
    Map("ucie_clk_dist_network.sv" -> dir / "ucie_clk_dist_network.sv")

  val extraModels = Seq(dir / "clk_tree_faults_pkg.sv")

  /** Leaf codes, as the model numbers them. */
  def rxTile(lane: Int): Int = lane
  val rxDiv: Int = 19
  val psijRefDiv: Int = 20
  def txTile(lane: Int): Int = 32 + lane
  val txDiv: Int = 52

  /** `dut` under Xcelium on the fault model, for `runPs`, no waveforms. */
  def simulate[T <: chisel3.RawModule](
      dut: => T,
      workDir: os.Path,
      runPs: Long,
      defines: Seq[String] = Seq()
  )(implicit p: Parameters): os.Path = {
    (extraModels ++ swapModels.values).foreach(m =>
      require(os.exists(m), s"$m is missing")
    )
    os.makeDir.all(workDir)
    val probe = workDir / "probe.tcl"
    os.write.over(probe, s"run $runPs\n")
    Utils.simulate(
      dut,
      Utils.writeXrunSimScriptWith(probe, defines),
      workDir,
      swapModels = swapModels,
      extraModels = extraModels
    )
    workDir
  }
}

/** Divider phase faults between two dies under PhyTest, A to B at 16 GT/s off
  * the bypass clock (a little off 8 GHz), with the forwarded clock at the
  * model's gated setting (34 taps, edge select 1; bring-up guide step 5).
  *
  * The bench reads every divider's phase from its `CLK16` pin (rises against
  * the global divider's, in input clock periods, less the same after bring-up)
  * and each hand-off's margin (from a tile's word update to the edge that takes
  * it), and holds each screen to what those phases predict: a data lane whose
  * tile is out of step with valid's screens as a misstart, the rest clean. Each
  * case shows the fault first, then the fallback the bring-up guide gives for
  * it:
  *
  *   1. Reset release skew, as the registers can make it (`UCIE_RST_RAW_SEL`
  *      with each tile's and global divider's raw reset released in a seeded
  *      order, a seeded number of chip cycles apart): with that direction's
  *      clock stopped every divider still starts in step; with it running they
  *      start out of step, the screen flags exactly the lanes the phases
  *      predict, and `reset_dividers` with the clocks stopped clears it. 2.
  *      Lost pulses (the fault model), each followed by its fallback:
  *      - one RX data tile k periods behind: that lane alone misstarts; the
  *        lane's `rxUiDelay` = 2k UI realigns it with no reset;
  *      - RX valid's tile: every data lane misstarts; `reset_dividers`;
  *      - the global RX divider half a word off: every lane's direct hand-off
  *        takes the word as the tile changes it (margin near 0); the backup
  *        hand-off (`sample_negedge`) has half a word;
  *      - one TX data tile: that lane misstarts at the far RX;
  *      - the global TX divider half a word off: the TX hand-off margin, and
  *        the backup hand-off;
  *      - the two TX clock lanes' tiles k periods behind the data: invisible
  *        with the clock running, but every gated burst loses its first 2k UI
  *        (the global delay line spans less than a period, so it can't move the
  *        clock back); `txUiDelay` = 2k UI on the data, valid and track lanes
  *        lines them up again.
  *
  * 3. A partner reset: one of die B's tiles loses pulses, as a runt at the
  * partner's reset could leave it, then die A's UCIe reset and bring-up again
  * while B's RX runs: the lane misstarts, and B's own RX realign (bring-up
  * guide section 2.4: `rxClkEn` low, `rxDividerRst` pulsed, `rxClkEn` high, RX
  * datapath and FSM resets), with A left as it is, clears it.
  *
  * `seed` picks the lanes, the reset release order and spacing and the k of
  * each case; the bench prints them.
  */
class ClkTreeSlipTestDriver(seed: Long) extends TwoDieTestDriver {
  override def desiredName: String = s"ClkTreeSlip_$seed"
  override def timeoutCycles: Int = 600000
  // A little off 8 GHz, so the 2 ns chip clock is not a whole number of
  // periods, as on silicon: otherwise every register-timed reset release
  // would land on the same clock phase.
  override def bypassHalfPeriodPs: Double = 62.6

  private val numLanes = UcieTLParams().numLanes
  private val rnd = new scala.util.Random(seed)
  private val packets = 64
  private val gatedPackets = Codegen.gateCheckPackets

  // The seed's choices.
  private val rxLane = rnd.nextInt(numLanes)
  private val rxK = 1 + rnd.nextInt(7) // under half a word: same hand-off word
  private val validK = 1 + rnd.nextInt(15)
  private val txLane = rnd.nextInt(numLanes)
  private val txK = 1 + rnd.nextInt(15)
  private val clkK = 1 + rnd.nextInt(7)
  private val partnerLane = rnd.nextInt(numLanes)
  private val partnerK = 1 + rnd.nextInt(15)
  private val rxOrder = rnd.shuffle((0 until 20).toList) // 19 tiles, global
  private val rxGaps = Seq.fill(20)(rnd.nextInt(24))
  private val txOrder = rnd.shuffle((0 until 21).toList) // 20 tiles, global
  private val txGaps = Seq.fill(21)(rnd.nextInt(24))

  private val a = "TwoDieSimTop.harness.dieA_ucieTL.phy"
  private val b = "TwoDieSimTop.harness.dieB_ucieTL.phy"
  // Dividers by index: the tiles in lane order, then the global divider.
  private val rxDivs =
    (0 until numLanes).map(l => s"rxdata$l.verilogBlackBox.CLK16") ++
      Seq(
        "rxvalid.verilogBlackBox.CLK16",
        "rxtrack.verilogBlackBox.CLK16",
        "rxClkP.verilogBlackBox.CLK16",
        "rxClkDiv.CLK16"
      )
  private val txDivs =
    (0 until numLanes).map(l => s"txdata$l.verilogBlackBox.CLK16") ++
      Seq(
        "txvalid.verilogBlackBox.CLK16",
        "txtrack.verilogBlackBox.CLK16",
        "txclkp.verilogBlackBox.CLK16",
        "txclkn.verilogBlackBox.CLK16",
        "txClkDiv.CLK16"
      )
  private val nRx = rxDivs.length // 20, global last
  private val nTx = txDivs.length // 21, global last
  private val validIdx = numLanes

  private def edgeMonitors(tag: String, phy: String, divs: Seq[String]) =
    divs.zipWithIndex
      .map { case (d, i) =>
        s"""always @(posedge $phy.$d) ${tag}Rise[$i] = $$realtime;
always @(negedge $phy.$d) ${tag}Fall[$i] = $$realtime;"""
      }
      .mkString("\n")

  private def sv(xs: Seq[Int]) = xs.mkString("'{", ", ", "}")

  setStimulus(
    desiredName,
    s"""
begin : clk_tree_slip
  int p[$nTx];
  real m[$nTx];
  bit whole;
  int flagged;

  $$display("clktree seed $seed: RX lane $rxLane by $rxK, valid by $validK, TX lane $txLane by $txK, clock lanes by $clkK, RX lane $partnerLane by $partnerK at A's reset");
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  // The model's gated-clock setting at 16 GT/s (34 taps, edge select 1)
  dieA.set_fwd_clk_phase(1, 0, 34);
  realign();
  take_baseline();
  screen_expect("baseline", 0);
  gated_check("baseline", whole);
  if (!whole) $$fatal(1, "gated bursts are not whole at the model's setting before any fault");

  // 1. Reset release skew through the raw resets, clocks stopped, then running
  raw_rx_skew(1);
  phases_rx(p, m);
  for (int i = 0; i < $nRx; i++)
    if (p[i] != 0) $$fatal(1, "RX divider %0d started %0d periods off with the clock stopped", i, p[i]);
  screen_expect("RX reset skew, clock stopped", 0);
  raw_rx_skew(0);
  phases_rx(p, m);
  flagged = 0;
  for (int l = 0; l < $numLanes; l++) if (p[l] != p[$validIdx]) flagged++;
  $$display("clktree: RX reset skew with the clock running: %0d data lanes out of step with valid", flagged);
  report_rx_margins("RX reset skew, clock running");
  if (flagged == 0) $$fatal(1, "the RX release skew left every lane in step with valid: no fault to screen for");
  screen_expect("RX reset skew, clock running", 1);
  realign();
  check_in_step("after reset_dividers (RX skew)");
  screen_expect("after reset_dividers (RX skew)", 0);

  raw_tx_skew(1);
  phases_tx(p, m);
  for (int i = 0; i < $nTx; i++)
    if (p[i] != 0) $$fatal(1, "TX divider %0d started %0d periods off with the clock stopped", i, p[i]);
  screen_expect("TX reset skew, clock stopped", 0);
  raw_tx_skew(0);
  phases_tx(p, m);
  flagged = 0;
  for (int l = 0; l < $numLanes; l++) if (p[l] != p[$validIdx]) flagged++;
  $$display("clktree: TX reset skew with the clock running: %0d data lanes out of step with valid", flagged);
  report_tx_margins("TX reset skew, clock running");
  if (flagged == 0) $$fatal(1, "the TX release skew left every lane in step with valid: no fault to screen for");
  screen_expect("TX reset skew, clock running", 1);
  realign();
  check_in_step("after reset_dividers (TX skew)");
  screen_expect("after reset_dividers (TX skew)", 0);

  // 2a. One RX data tile $rxK periods behind; its rxUiDelay realigns it
  lose(1, ${ClkTreeFaults.rxTile(rxLane)}, $rxK);
  phases_rx(p, m);
  if (p[$rxLane] != $rxK) $$fatal(1, "RX lane $rxLane's tile is %0d periods off, not $rxK", p[$rxLane]);
  screen_expect("RX lane $rxLane $rxK behind", 1);
  if (cls[$rxLane] != `SCREEN_MISSTART) $$fatal(1, "RX lane $rxLane screened %0d, not a misstart", cls[$rxLane]);
  `WRITE_UCIE(dieB.regDrv, `RX_UI_DELAY + $rxLane * `RX_UI_DELAY_WIDTH, ${2 * rxK});
  screen_expect("RX lane $rxLane realigned by rxUiDelay ${2 * rxK}", 0);
  `WRITE_UCIE(dieB.regDrv, `RX_UI_DELAY + $rxLane * `RX_UI_DELAY_WIDTH, 0);
  realign();
  check_in_step("after reset_dividers (RX lane)");

  // 2b. RX valid's tile $validK periods behind
  lose(1, ${ClkTreeFaults.rxTile(validIdx)}, $validK);
  phases_rx(p, m);
  screen_expect("RX valid $validK behind", 1);
  realign();
  check_in_step("after reset_dividers (valid)");
  screen_expect("after reset_dividers (valid)", 0);

  // 2c. The global RX divider half a word off every tile
  lose(1, ${ClkTreeFaults.rxDiv}, 8);
  phases_rx(p, m);
  report_rx_margins("global RX divider 8 behind");
  rx_negedge(1);
  report_rx_margins("global RX divider 8 behind, backup hand-off");
  screen_expect("global RX divider 8 behind, backup hand-off", 0);
  rx_negedge(0);
  realign();
  check_in_step("after reset_dividers (RX global)");

  // 2d. One TX data tile $txK periods behind
  lose(0, ${ClkTreeFaults.txTile(txLane)}, $txK);
  phases_tx(p, m);
  if (p[$txLane] != $txK) $$fatal(1, "TX lane $txLane's tile is %0d periods off, not $txK", p[$txLane]);
  screen_expect("TX lane $txLane $txK behind", 1);
  if (cls[$txLane] != `SCREEN_MISSTART) $$fatal(1, "TX lane $txLane screened %0d at B, not a misstart", cls[$txLane]);
  realign();
  check_in_step("after reset_dividers (TX lane)");
  screen_expect("after reset_dividers (TX lane)", 0);

  // 2e. The global TX divider half a word off every tile
  lose(0, ${ClkTreeFaults.txDiv}, 8);
  phases_tx(p, m);
  report_tx_margins("global TX divider 8 behind");
  tx_negedge(1);
  report_tx_margins("global TX divider 8 behind, backup hand-off");
  screen_expect("global TX divider 8 behind, backup hand-off", 0);
  tx_negedge(0);
  realign();
  check_in_step("after reset_dividers (TX global)");

  // 2f. Both TX clock lanes' tiles $clkK periods behind the data
  lose(0, ${ClkTreeFaults.txTile(numLanes + 2)}, $clkK);
  lose(0, ${ClkTreeFaults.txTile(numLanes + 3)}, $clkK);
  phases_tx(p, m);
  if (p[${numLanes + 2}] != $clkK || p[${numLanes + 3}] != $clkK)
    $$fatal(1, "the clock lanes' tiles are %0d and %0d periods off, not $clkK", p[${numLanes + 2}], p[${numLanes + 3}]);
  screen_expect("clock lanes $clkK behind, clock running", 0);
  gated_check("clock lanes $clkK behind", whole);
  if (whole) $$fatal(1, "gated bursts arrived whole with the forwarded clock ${2 * clkK} UI behind the data");
  for (int l = 0; l < ${numLanes + 2}; l++)
    `WRITE_UCIE(dieA.regDrv, `TX_UI_DELAY + l * `TX_UI_DELAY_WIDTH, ${2 * clkK});
  gated_check("clock lanes $clkK behind, data delayed ${2 * clkK} UI", whole);
  if (!whole) $$fatal(1, "gated bursts still not whole with the data delayed ${2 * clkK} UI");
  for (int l = 0; l < ${numLanes + 2}; l++)
    `WRITE_UCIE(dieA.regDrv, `TX_UI_DELAY + l * `TX_UI_DELAY_WIDTH, 0);
  realign();
  check_in_step("after reset_dividers (clock lanes)");
  gated_check("after reset_dividers (clock lanes)", whole);
  if (!whole) $$fatal(1, "gated bursts not whole after reset_dividers");
  // 3. A partner reset: B's lane $partnerLane tile loses $partnerK pulses, as
  // a runt at the partner's reset could leave it, then die A's UCIe reset
  // and bring-up again while B's RX runs; then B realigns its own RX alone,
  // as the bring-up guide's section 2.4 gives it, with A left as it is.
  lose(1, ${ClkTreeFaults.rxTile(partnerLane)}, $partnerK);
  dieA.setup_ucie();
  dieA.seed_lfsrs();
  dieA.set_fwd_clk_phase(1, 0, 34);
  screen_expect("after A's reset, B's lane $partnerLane $partnerK behind", 1);
  if (cls[$partnerLane] != `SCREEN_MISSTART) $$fatal(1, "lane $partnerLane screened %0d after A's reset, not a misstart", cls[$partnerLane]);
  dieB.set_rx_clk_en(0);
  `WRITE_UCIE(dieB.regDrv, `RX_DIVIDER_RST, 64'h1);
  `WRITE_UCIE(dieB.regDrv, `RX_DIVIDER_RST, 64'h0);
  dieB.set_rx_clk_en(1);
  `WRITE_UCIE(dieB.regDrv, `RX_DATAPATH_RST, 64'h1);
  `WRITE_UCIE(dieB.regDrv, `RX_FSM_RST, 64'h1);
  phases_rx(p, m);
  for (int i = 0; i < $nRx; i++)
    if (p[i] != 0) $$fatal(1, "after B's RX realign, RX divider %0d is %0d periods off", i, p[i]);
  screen_expect("after B's own RX realign (guide 2.4)", 0);
  gated_check("after B's own RX realign (guide 2.4)", whole);
  if (!whole) $$fatal(1, "gated bursts not whole after A's reset and B's RX realign");

  screen_expect("end", 0);
  $$display("divider releases with the RX clock running: %0d", rx_release_running);
  $$display("TEST PASSED");
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = s"""
// The last screen's class for each data lane.
int cls[$numLanes];

// Divider edges: die B's RX (tiles in lane order, the clock P lane's, then the
// global divider) and die A's TX (tiles in lane order, then the global).
realtime bRise[$nRx], bFall[$nRx], aRise[$nTx], aFall[$nTx];
${edgeMonitors("b", b, rxDivs)}
${edgeMonitors("a", a, txDivs)}
// Each divider's rise against its global divider's, after bring-up.
real bBase[$nRx], aBase[$nTx];
localparam real T_PS = ${2 * bypassHalfPeriodPs};
localparam real WORD_PS = 16 * T_PS;

function automatic real wrap(real d);
  while (d < 0.0) d = d + WORD_PS;
  while (d >= WORD_PS) d = d - WORD_PS;
  return d;
endfunction

// Periods from x to y, both modulo a word, rounded: 0 to 15.
function automatic int periods(real d);
  int n;
  n = $$rtoi(wrap(d) / T_PS + 0.5);
  return n % 16;
endfunction

task automatic settle();
  #(8 * WORD_PS);
endtask

task automatic take_baseline();
  settle();
  for (int i = 0; i < $nRx; i++) bBase[i] = bRise[i] - bRise[${nRx - 1}];
  for (int i = 0; i < $nTx; i++) aBase[i] = aRise[i] - aRise[${nTx - 1}];
endtask

// Each RX divider's phase against the global's, less bring-up's, in periods
// (`p`), and each tile's direct hand-off margin (`m`, ps): from the tile's
// word update (its CLK16 fall) to the global divider's next rise, or from
// that rise to the next update, the nearer.
task automatic phases_rx(output int p[$nTx], output real m[$nTx]);
  settle();
  for (int i = 0; i < $nRx; i++) begin
    real d;
    p[i] = periods(bRise[i] - bRise[${nRx - 1}] - bBase[i]);
    d = wrap(bRise[${nRx - 1}] - bFall[i]);
    m[i] = d < WORD_PS - d ? d : WORD_PS - d;
  end
  $$write("clktree: RX phases:");
  for (int i = 0; i < $nRx; i++) $$write(" %0d", p[i]);
  $$write("\\n");
endtask

// The same for die A's TX: a tile loads on its CLK16 rise, the hand-off
// changes on the global divider's fall.
task automatic phases_tx(output int p[$nTx], output real m[$nTx]);
  settle();
  for (int i = 0; i < $nTx; i++) begin
    real d;
    p[i] = periods(aRise[i] - aRise[${nTx - 1}] - aBase[i]);
    d = wrap(aRise[i] - aFall[${nTx - 1}]);
    m[i] = d < WORD_PS - d ? d : WORD_PS - d;
  end
  $$write("clktree: TX phases:");
  for (int i = 0; i < $nTx; i++) $$write(" %0d", p[i]);
  $$write("\\n");
endtask

task automatic check_in_step(input string tag);
  int p[$nTx];
  real m[$nTx];
  phases_rx(p, m);
  for (int i = 0; i < $nRx; i++)
    if (p[i] != 0) $$fatal(1, "%s: RX divider %0d is %0d periods off", tag, i, p[i]);
  phases_tx(p, m);
  for (int i = 0; i < $nTx; i++)
    if (p[i] != 0) $$fatal(1, "%s: TX divider %0d is %0d periods off", tag, i, p[i]);
endtask

// The hand-off margins of every RX data lane and valid: direct (rise) and
// backup (fall), the least of each.
task automatic report_rx_margins(input string tag);
  real dmin, bmin;
  settle();
  dmin = WORD_PS;
  bmin = WORD_PS;
  for (int i = 0; i <= $validIdx; i++) begin
    real d, e;
    d = wrap(bRise[${nRx - 1}] - bFall[i]);
    d = d < WORD_PS - d ? d : WORD_PS - d;
    e = wrap(bFall[${nRx - 1}] - bFall[i]);
    e = e < WORD_PS - e ? e : WORD_PS - e;
    if (d < dmin) dmin = d;
    if (e < bmin) bmin = e;
  end
  $$display("clktree: %s: RX hand-off margin, least over the lanes: direct %0.1f ps, backup %0.1f ps (word %0.1f ps)",
           tag, dmin, bmin, WORD_PS);
endtask

task automatic report_tx_margins(input string tag);
  real dmin, bmin;
  settle();
  dmin = WORD_PS;
  bmin = WORD_PS;
  for (int i = 0; i <= $validIdx; i++) begin
    real d, e;
    d = wrap(aRise[i] - aFall[${nTx - 1}]);
    d = d < WORD_PS - d ? d : WORD_PS - d;
    e = wrap(aRise[i] - aRise[${nTx - 1}]);
    e = e < WORD_PS - e ? e : WORD_PS - e;
    if (d < dmin) dmin = d;
    if (e < bmin) bmin = e;
  end
  $$display("clktree: %s: TX hand-off margin, least over the lanes: direct %0.1f ps, backup %0.1f ps (word %0.1f ps)",
           tag, dmin, bmin, WORD_PS);
endtask

// Takes `n` pulses from leaf `leaf` of die `die`'s tree, and waits until it
// has lost them.
task automatic lose(input int die, input int leaf, input int n);
  $$display("clktree: die %0d leaf %0d to lose %0d pulses", die, leaf, n);
  clk_tree_faults_pkg::lose[die][leaf] += n;
  wait (clk_tree_faults_pkg::lose[die][leaf] == 0);
endtask

// Releases with the RX clock running, at die B's valid tile, the shared
// divider reset's (the last edge at the tree's root within two periods).
int rx_release_running = 0;
realtime bRootRise = -1.0;
always @(posedge $b.clkDist.verilogBlackBox.rxClkSel) bRootRise = $$realtime;
always @(negedge $b.rxvalid.verilogBlackBox.RESET)
  if (bRootRise >= 0.0 && $$realtime - bRootRise < 2 * T_PS) begin
    rx_release_running++;
    $$display("clktree: die B's RX valid tile left reset %0.1f ps after an RX clock edge", $$realtime - bRootRise);
  end

// `reset_dividers` on both dies, with A's TX clock and B's RX clock stopped
// (bring-up guide 2.5): every divider on the link restarts in step.
task automatic realign();
  dieA.set_clk_en(0);
  dieB.set_rx_clk_en(0);
  dieA.reset_dividers();
  dieB.reset_dividers();
  dieB.set_rx_clk_en(1);
  dieA.set_clk_en(1);
endtask

// Die B's RX tiles and global divider held through the raw resets, then
// released one by one in the seed's order, the seed's number of chip cycles
// apart, with A's TX clock (B's RX clock) stopped or running.
task automatic raw_rx_skew(input bit stopped);
  int order[20] = ${sv(rxOrder)};
  int gaps[20] = ${sv(rxGaps)};
  reg [63:0] tiles, divs;
  if (stopped) begin
    dieA.set_clk_en(0);
    dieB.set_rx_clk_en(0);
  end
  tiles = (64'h1 << ${nRx - 1}) - 1;
  divs = 64'h2;
  `WRITE_UCIE(dieB.regDrv, `PHY_RST_RAW_TX_TILE, 64'h0);
  `WRITE_UCIE(dieB.regDrv, `PHY_RST_RAW_RX_CLK_GATE, 64'h0);
  `WRITE_UCIE(dieB.regDrv, `PHY_RST_RAW_RX_TILE, tiles);
  `WRITE_UCIE(dieB.regDrv, `PHY_RST_RAW_DIVIDER, divs);
  `WRITE_UCIE(dieB.regDrv, `RST_RAW_SEL, 64'h1);
  repeat (16) @(posedge digitalClock);
  for (int j = 0; j < 20; j++) begin
    repeat (gaps[j]) @(posedge digitalClock);
    if (order[j] == ${nRx - 1}) begin
      divs = 64'h0;
      `WRITE_UCIE(dieB.regDrv, `PHY_RST_RAW_DIVIDER, divs);
    end else begin
      tiles = tiles & ~(64'h1 << order[j]);
      `WRITE_UCIE(dieB.regDrv, `PHY_RST_RAW_RX_TILE, tiles);
    end
  end
  `WRITE_UCIE(dieB.regDrv, `RST_RAW_SEL, 64'h0);
  if (stopped) begin
    dieB.set_rx_clk_en(1);
    dieA.set_clk_en(1);
  end
endtask

// The same for die A's TX tiles and global divider.
task automatic raw_tx_skew(input bit stopped);
  int order[21] = ${sv(txOrder)};
  int gaps[21] = ${sv(txGaps)};
  reg [63:0] tiles, divs;
  if (stopped) begin
    dieA.set_clk_en(0);
    dieA.wait_tx_gate();
  end
  tiles = (64'h1 << ${nTx - 1}) - 1;
  divs = 64'h1;
  `WRITE_UCIE(dieA.regDrv, `PHY_RST_RAW_RX_TILE, 64'h0);
  `WRITE_UCIE(dieA.regDrv, `PHY_RST_RAW_RX_CLK_GATE, 64'h0);
  `WRITE_UCIE(dieA.regDrv, `PHY_RST_RAW_TX_TILE, tiles);
  `WRITE_UCIE(dieA.regDrv, `PHY_RST_RAW_DIVIDER, divs);
  `WRITE_UCIE(dieA.regDrv, `RST_RAW_SEL, 64'h1);
  repeat (16) @(posedge digitalClock);
  for (int j = 0; j < 21; j++) begin
    repeat (gaps[j]) @(posedge digitalClock);
    if (order[j] == ${nTx - 1}) begin
      divs = 64'h0;
      `WRITE_UCIE(dieA.regDrv, `PHY_RST_RAW_DIVIDER, divs);
    end else begin
      tiles = tiles & ~(64'h1 << order[j]);
      `WRITE_UCIE(dieA.regDrv, `PHY_RST_RAW_TX_TILE, tiles);
    end
  end
  `WRITE_UCIE(dieA.regDrv, `RST_RAW_SEL, 64'h0);
  if (stopped) dieA.set_clk_en(1);
endtask

task automatic rx_negedge(input bit neg);
  for (int l = 0; l < ${numLanes + 2}; l++)
    dieB.write_rxctl(l, `RXCTL_SAMPLE_NEGEDGE_OFS, neg);
endtask

task automatic tx_negedge(input bit neg);
  for (int l = 0; l < ${numLanes + 4}; l++)
    dieA.write_txctl(l, `TXCTL_SAMPLE_NEGEDGE_OFS, neg);
endtask

task automatic unpause();
  `WRITE_UCIE(dieB.regDrv, `RX_PAUSE_COUNTERS, 64'h0);
  `WRITE_UCIE(dieB.regDrv, `RX_AUTO_SEED, 64'h0);
endtask

// One LFSR run A to B, auto-seeded at B or not; returns B's packet count with
// its counters paused (`unpause` after reading them).
task automatic run(input bit auto, output [63:0] pk);
  `WRITE_UCIE(dieB.regDrv, `RX_AUTO_SEED, auto);
  dieB.rx_arm_lfsr($packets);
  dieA.tx_send_lfsr($packets);
  dieB.rx_wait_packets($packets);
  `WRITE_UCIE(dieB.regDrv, `RX_PAUSE_COUNTERS, 64'h1);
  `READ_UCIE(dieB.regDrv, `RX_PACKETS_RECEIVED, pk);
endtask

// The misstart screen at B (bring-up guide step 8), each data lane sorted by
// `screen_class` into `cls`, held to the phases: with `faulty` 0 every lane
// must be clean; with 1, exactly the lanes whose tile (B's RX, or A's TX) is
// out of step with valid's must be misstarts, the rest clean.
task automatic screen_expect(input string tag, input bit faulty);
  reg [63:0] pk, nom[$numLanes], ear[$numLanes], lat[$numLanes], au[$numLanes];
  int pr[$nTx], pt[$nTx];
  real m[$nTx];
  phases_rx(pr, m);
  phases_tx(pt, m);
  run(0, pk);
  for (int l = 0; l < $numLanes; l++) begin
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, nom[l]);
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS_EARLY + l * `RX_BIT_ERRORS_EARLY_WIDTH, ear[l]);
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS_LATE + l * `RX_BIT_ERRORS_LATE_WIDTH, lat[l]);
  end
  unpause();
  if (pk < $packets) $$fatal(1, "screen %s: %0d of $packets packets", tag, pk);
  run(1, pk);
  for (int l = 0; l < $numLanes; l++)
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, au[l]);
  unpause();
  if (pk < $packets) $$fatal(1, "screen %s: auto-seeded, %0d of $packets packets", tag, pk);
  for (int l = 0; l < $numLanes; l++) begin
    bit off;
    off = (pr[l] != pr[$validIdx]) || (pt[l] != pt[$validIdx]);
    cls[l] = dieB.screen_class($packets, nom[l], ear[l], lat[l], au[l]);
    $$display("  screen %s: lane %0d tile phases RX %0d TX %0d (valid %0d %0d) nominal %0d early %0d late %0d auto-seeded %0d: class %0d",
             tag, l, pr[l], pt[l], pr[$validIdx], pt[$validIdx], nom[l], ear[l], lat[l], au[l], cls[l]);
    if (!faulty && cls[l] != `SCREEN_CLEAN)
      $$fatal(1, "screen %s: lane %0d is class %0d, not clean", tag, l, cls[l]);
    if (faulty && off && cls[l] != `SCREEN_MISSTART)
      $$fatal(1, "screen %s: lane %0d is out of step with valid but class %0d, not a misstart", tag, l, cls[l]);
    if (faulty && !off && cls[l] != `SCREEN_CLEAN)
      $$fatal(1, "screen %s: lane %0d is in step with valid but class %0d, not clean", tag, l, cls[l]);
  end
endtask

// A's gated-clock check to B (bring-up guide step 11): `whole` if every burst
// arrived with no error.
task automatic gated_check(input string tag, output bit whole);
  dieB.gate_check_rx_arm($gatedPackets);
  dieA.gate_check_tx_send($gatedPackets, 1);
  // The report waits for the run; the counters stay for the bench to read.
  dieB.gate_check_report(0, $gatedPackets);
  dieB.bm_clean($gatedPackets, whole);
  $$display("clktree: gated check %s: %0s", tag, whole ? "whole" : "NOT whole");
  dieA.gate_check_tx_done();
endtask
"""
  )
}

/** Controller runs on the clock tree fault model: monitors, and the faults at
  * the points of a two-die bring-up where silicon could make them.
  */
object ClkTreeController {
  private def phy(d: String) = s"TwoDieSimTop.harness.die${d}_ucieTL.phy"

  /** Every release of a die's shared RX or TX divider reset (at its valid
    * tile), and whether that direction's clock was running at the tile: an edge
    * within two of its periods before. Counted in `release_running`.
    */
  val monitors: String = Seq("A", "B")
    .flatMap { d =>
      Seq(
        (
          "rx",
          s"${phy(d)}.clkDist.verilogBlackBox.rxLaneClk[16]",
          s"${phy(d)}.rxvalid.verilogBlackBox.RESET"
        ),
        (
          "tx",
          s"${phy(d)}.clkDist.verilogBlackBox.txLaneClk[16]",
          s"${phy(d)}.txvalid.verilogBlackBox.RESET"
        )
      ).map { case (dir, clk, rst) =>
        val v = s"rel_${dir}_$d"
        s"""
realtime ${v}_last = -1.0, ${v}_period = 1.0e9;
always @(posedge $clk) begin
  if (${v}_last >= 0.0) ${v}_period = $$realtime - ${v}_last;
  ${v}_last = $$realtime;
end
always @(negedge $rst)
  if (${v}_last >= 0.0 && $$realtime - ${v}_last < 2 * ${v}_period && ${v}_period < 1000.0) begin
    release_running++;
    $$display("clktree: die $d's $dir dividers left reset %0.1f ps after a clock edge (period %0.1f ps), at %0t",
              $$realtime - ${v}_last, ${v}_period, $$realtime);
  end else
    $$display("clktree: die $d's $dir dividers left reset with the clock stopped, at %0t", $$realtime);"""
      }
    }
    .mkString("\nint release_running = 0;", "\n", "\n") + Seq("A", "B")
    .map { d =>
      s"""
// Where a runt on die $d's forwarded clock starts: the TX clock gate's
// quadrature output, the P clock lane's TX tile clock and its pad, and its
// driver enables.
clk_tree_pulse_monitor mon_${d}_txclkq_gate (.clk(${phy(
          d
        )}.clkTile.txClkGate.TxClkQ_out));
clk_tree_pulse_monitor mon_${d}_txclkp_tile (.clk(${phy(
          d
        )}.txclkp.verilogBlackBox.clk));
clk_tree_pulse_monitor mon_${d}_txclkp_pad (.clk(${phy(
          d
        )}.txclkp.verilogBlackBox.D2D_TX));
always @(${phy(d)}.txclkp.verilogBlackBox.ENP or ${phy(
          d
        )}.txclkp.verilogBlackBox.ENN)
  $$display("clktree: die $d's P clock lane driver ENP %b ENN %b at %0t",
            ${phy(d)}.txclkp.verilogBlackBox.ENP, ${phy(
          d
        )}.txclkp.verilogBlackBox.ENN, $$realtime);"""
    }
    .mkString("\n")

  /** Runts into each die's RX dividers (after its RX clock gate) since they
    * last left reset, and since its LTSM entered MBTRAIN.LINKSPEED, the last
    * per-lane check before ACTIVE. Every RX divider of a die is in step after a
    * release with its clock stopped, and only a runt some count and others
    * don't (which the model can't show: every leaf here is one net) can put
    * them out of step again. `check_no_late_runts` fails on any.
    */
  val lateRunts: String = Seq("A", "B")
    .map { d =>
      val gate = s"${phy(d)}.clkDist.verilogBlackBox.mon_gate.runts"
      s"""
int runts_at_release_$d = 0, runts_at_linkspeed_$d = -1;
always @(negedge ${phy(
          d
        )}.rxvalid.verilogBlackBox.RESET) runts_at_release_$d = $gate;
always @(`LTSM_$d.io_currentState)
  if (`LTSM_$d.io_currentState == 5'h13 && runts_at_linkspeed_$d < 0)
    runts_at_linkspeed_$d = $gate;"""
    }
    .mkString("\n") + s"""
task automatic check_no_late_runts();
  int ra, rb, la, lb;
  ra = ${phy("A")}.clkDist.verilogBlackBox.mon_gate.runts - runts_at_release_A;
  rb = ${phy("B")}.clkDist.verilogBlackBox.mon_gate.runts - runts_at_release_B;
  la = ${phy(
      "A"
    )}.clkDist.verilogBlackBox.mon_gate.runts - runts_at_linkspeed_A;
  lb = ${phy("B")}.clkDist.verilogBlackBox.mon_gate.runts - runts_at_linkspeed_B;
  $$display("clktree: runts into the RX dividers since they last left reset: A %0d, B %0d; from LINKSPEED on: A %0d, B %0d",
            ra, rb, la, lb);
  if (runts_at_linkspeed_A < 0 || runts_at_linkspeed_B < 0) $$fatal(1, "an LTSM never reached LINKSPEED");
  if (la != 0 || lb != 0) $$fatal(1, "a runt reached the RX dividers after the last per-lane check");
  if (ra != 0 || rb != 0) $$fatal(1, "a runt reached the RX dividers after they last left reset");
endtask
"""

  /** Die B's RX data lane `lane` loses `k` pulses. */
  def slipB(lane: Int, k: Int, why: String): String = s"""
  // $why
  $$display("clktree: die B's RX lane $lane tile to lose $k pulses");
  clk_tree_faults_pkg::lose[1][${ClkTreeFaults.rxTile(lane)}] += $k;
  wait (clk_tree_faults_pkg::lose[1][${ClkTreeFaults.rxTile(lane)}] == 0);
"""

  def simulate(cfg: TwoDieBringup): os.Path = {
    implicit val p: Parameters = Parameters.empty
    ClkTreeFaults.simulate(
      new TwoDieSimTop(
        new ControllerTwoDieTestDriver(
          cfg.copy(extraTopItems = monitors + lateRunts)
        ),
        channelDelayPs = 40.0
      ),
      Utils.buildRoot / s"ClkTreeCtrl_${cfg.name}",
      cfg.timeoutCycles.toLong * 2000 + 1000000
    )
  }
}

class ClkTreeFaultSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty

  describe("Divider phase faults between two dies under PhyTest at 16 GT/s") {
    for (seed <- Seq(1L, 2L, 3L))
      it(
        s"should start every divider in step through any reset release skew with the clocks stopped, and screen and clear each divider fault, seed $seed, using Xcelium"
      ) {
        val dir = ClkTreeFaults.simulate(
          new TwoDieSimTop(
            new ClkTreeSlipTestDriver(seed),
            channelDelayPs = BringupMeasurementDriver.channelDelayPs
          ),
          Utils.buildRoot / s"ClkTreeSlip_$seed",
          600000L * 2000 + 1000000
        )
        val log = os.read.lines(dir / "sim" / "xrun.log")
        assert(log.exists(_.contains("TEST PASSED")), s"no TEST PASSED in $dir")
      }
  }

  describe(
    "The UCIe controller between two dies on the clock tree fault model"
  ) {
    def logOf(dir: os.Path) = os.read.lines(dir / "sim" / "xrun.log")
    def show(lines: Seq[String]) =
      lines.filter(_.contains("clktree:")).foreach(println)

    for (
      (name, cfg) <- Seq(
        "with REPAIRCLK's clock switch, bypass at 8 GHz" ->
          TwoDieBringup(
            "monitor_explicit_repairclk",
            afterTraffic = "  check_no_late_runts();\n"
          ),
        "with REPAIRCLK's clock switch, bypass off 8 GHz" ->
          TwoDieBringup(
            "monitor_explicit_repairclk_off8",
            afterTraffic = "  check_no_late_runts();\n",
            bypassHalfPs = Some(62.6)
          ),
        "with the generated bring-up on both dies, bypass at 8 GHz" ->
          TwoDieBringup(
            "monitor_generated",
            generated = true,
            afterTraffic = "  check_no_late_runts();\n"
          ),
        "with the forwarded clock parked in ACTIVE after the generated bring-up" ->
          TwoDieBringup(
            "monitor_strobe_generated",
            generated = true,
            strobeWords = Some(Codegen.strobePostambleWords),
            atEnd = "  check_no_late_runts();\n",
            bypassHalfPs = Some(62.6)
          ),
        // At 8 GHz: off it, REPAIRCLK's switch back cuts a pulse into the RX
        // dividers (the case above, ignored), which this one isn't about
        "through a retrain from LinkControl" ->
          TwoDieBringup(
            "monitor_retrain",
            retrain = true,
            atEnd = "  check_no_late_runts();\n"
          ),
        "with the generated bring-up on both dies, bypass off 8 GHz" ->
          TwoDieBringup(
            "monitor_generated_off8",
            generated = true,
            afterTraffic = "  check_no_late_runts();\n",
            bypassHalfPs = Some(62.6)
          ),
        // The same with the ZQ codes, which the `_zq` bring-up writes into
        // the drivers in the same gated window
        "with the generated bring-up at ZQ codes on both dies, bypass off 8 GHz" ->
          TwoDieBringup(
            "monitor_generated_zq_off8",
            generated = true,
            zqCodes = Some(ZqTraining.codes),
            afterTraffic = "  check_no_late_runts();\n",
            bypassHalfPs = Some(62.6)
          )
      )
    ) {
      val title =
        s"should release every divider with its clock stopped, and let no runt into a running RX divider after that, $name, using Xcelium"
      def body(): Unit = {
        val lines = logOf(ClkTreeController.simulate(cfg))
        show(lines)
        assert(lines.exists(_.contains("TEST PASSED")))
        assert(
          !lines.exists(_.contains("after a clock edge")),
          "a divider reset was released with its clock running"
        )
      }
      // REPAIRCLK's switch back moves the RX mux with the clocks running
      // (bring-up guide 8.5); the generated bring-ups bypass REPAIRCLK, and
      // SoftwareWaySpec runs software's switch through the RX gate instead.
      if (name == "with REPAIRCLK's clock switch, bypass off 8 GHz")
        ignore(title)(body())
      else it(title)(body())
    }

    val slip = ClkTreeController.slipB(
      3,
      5,
      "A pulse die B's lane 3 tile misses, after the dividers were reset"
    )
    // The width the link came up at: degraded on either die or not
    val width = """
  $display("clktree: width degraded: A %0d B %0d", `LTSM_A.io_widthDegraded, `LTSM_B.io_widthDegraded);
"""
    it(
      "should train at half width with die B's RX lane 3 five periods out of step, REPAIRCLK bypassed, using Xcelium"
    ) {
      val lines = logOf(
        ClkTreeController.simulate(
          TwoDieBringup(
            "slip_before_handover",
            repairClkBypass = true,
            beforeHandover = slip,
            afterTraffic = width
          )
        )
      )
      show(lines)
      assert(lines.exists(_.contains("TEST PASSED")))
      assert(
        !lines.exists(_.contains("clktree: width degraded: A 0 B 0")),
        "the link came up at full width with a lane out of step"
      )
    }
    it(
      "should train at full width with die B's RX lane 3 five periods out of step and its rxUiDelay at 10 UI, REPAIRCLK bypassed, using Xcelium"
    ) {
      val lines = logOf(
        ClkTreeController.simulate(
          TwoDieBringup(
            "slip_before_handover_ui_delay",
            repairClkBypass = true,
            beforeHandover = slip +
              "  `WRITE_UCIE(dieB.regDrv, `RX_UI_DELAY + 3 * `RX_UI_DELAY_WIDTH, 64'd10);\n",
            afterTraffic = width
          )
        )
      )
      show(lines)
      assert(lines.exists(_.contains("TEST PASSED")))
      assert(lines.exists(_.contains("clktree: width degraded: A 0 B 0")))
    }
    // Die B's valid tile out of step: every data lane is off against the
    // word boundary B's aligner finds on valid, so no half of the link
    // passes REPAIRMB. With REPAIRCLK bypassed nothing in training resets
    // the RX dividers, so every retry fails the same way; REPAIRCLK's own
    // clock switch restarts them on a clean edge, so the link trains.
    def validSlip(bypass: Boolean) = TwoDieBringup(
      s"valid_slip_before_handover${if (bypass) "" else "_repairclk"}",
      repairClkBypass = bypass,
      beforeHandover = ClkTreeController.slipB(
        16,
        5,
        "A pulse die B's valid tile misses, after the dividers were reset"
      ),
      afterTraffic = width,
      linkUpUs = 300.0
    )
    it(
      "should fail every training retry with die B's RX valid tile five periods out of step, REPAIRCLK bypassed, using Xcelium"
    ) {
      val cfg = validSlip(bypass = true)
      // The run ends in the bench's own fatal, so only this run's log counts
      os.remove(
        Utils.buildRoot / s"ClkTreeCtrl_${cfg.name}" / "sim" / "xrun.log"
      )
      try ClkTreeController.simulate(cfg)
      catch { case _: os.SubprocessException => () }
      val lines = logOf(Utils.buildRoot / s"ClkTreeCtrl_${cfg.name}")
      lines.filter(_.contains("PHY error log")).foreach(println)
      val errors = lines.count(_.contains("LTSM A -> 0x18"))
      println(s"die A entered TRAINERROR $errors times")
      assert(!lines.exists(_.contains("-> 0x17")), "the link reached ACTIVE")
      assert(errors >= 2, "die A did not fail training again on a retry")
    }
    it(
      "should train with die B's RX valid tile five periods out of step through REPAIRCLK's clock switch, using Xcelium"
    ) {
      val lines = logOf(ClkTreeController.simulate(validSlip(bypass = false)))
      show(lines)
      assert(lines.exists(_.contains("TEST PASSED")))
      assert(lines.exists(_.contains("clktree: width degraded: A 0 B 0")))
    }

    // A dead forwarded clock into die B (A's P clock trace open): B's
    // software holds its RX on its own TX quadrature clock, switched with
    // both its clocks stopped, as `repairclk_setup` does. Both dies share
    // the reference, so B's TX clock runs at A's rate, a fixed phase off.
    // REPAIRCLK bypassed, as the generated bring-ups do, and 4 GT/s. B's
    // quadrature clock then sets both where B samples A's data and where A
    // samples B's, so whether one setting serves both depends on the dies'
    // clock offset: at the bench's and half a UI more the 4 GT/s entry's
    // phase leaves both 45 ps from an edge. A quarter UI more (62 ps) still
    // trains and carries traffic, but B samples 18 ps from A's edges, under
    // the bench's floor: there the phase has to be searched for.
    for (offsetPs <- Seq(0, 125))
      it(
        s"should train at 4 GT/s and carry traffic with A's forwarded clock to B open and B's RX on its own TX clock, die B $offsetPs ps behind, using Xcelium"
      ) {
        val name = s"dead_clock_lane_b_on_txclkq_$offsetPs"
        val log = Utils.buildRoot / s"ClkTreeCtrl_$name" / "sim" / "xrun.log"
        os.remove(log)
        try
          ClkTreeController.simulate(
            TwoDieBringup(
              name,
              dieBPhasePs = offsetPs.toDouble,
              repairClkBypass = true,
              hwFullRate = false,
              beforeHandover = """
  clkPBrokenAtoB = 1'b1;
  dieB.set_rx_clk_en(64'h0);
  dieB.set_clk_en(64'h0);
  dieB.wait_tx_gate();
  `WRITE_UCIE(dieB.regDrv, `RX_CLK_FROM_TX_Q, 64'h1);
  dieB.set_rx_clk_en(64'h1);
  dieB.set_clk_en(64'h1);
  $display("clktree: A's P clock to B open; B's RX on its own TX clock");
""",
              afterTraffic = width
            )
          )
        catch { case _: os.SubprocessException => () }
        val lines = os.read.lines(log)
        show(lines)
        lines.filter(_.contains("worst margin")).foreach(println)
        assert(lines.exists(_.contains("TEST PASSED")))
      }

    // TileLink frames carry no error check: a lane out of step in ACTIVE
    // corrupts every transfer with the link still up. This records that;
    // nothing in the link fixes it.
    it(
      "should corrupt TileLink data with the link up after die B's RX lane 3 slips in ACTIVE, using Xcelium"
    ) {
      val after = slip + """
  begin
    bit ok;
    reg [63:0] r;
    int bad;
    bad = 0;
    for (int i = 0; i < 8; i++) begin
      bounded_access(1'b0, 1'b1, 64'h8 * i, 64'hc000_0000_0000_0000 + i, 20.0e6, ok, r);
      if (!ok) begin
        $display("clktree: after the slip, A's write %0d got no response", i);
        break;
      end
    end
    for (int i = 0; i < 8 && ok; i++) begin
      bounded_access(1'b0, 1'b0, 64'h8 * i, 64'h0, 20.0e6, ok, r);
      if (!ok) $display("clktree: after the slip, A's read %0d got no response", i);
      else if (r !== 64'hc000_0000_0000_0000 + i) begin
        bad++;
        $display("clktree: after the slip, A read %h from word %0d, wanted %h", r, i, 64'hc000_0000_0000_0000 + i);
      end
    end
    $display("clktree: after the slip in ACTIVE: completed %0d, %0d words read back wrong; LTSM A 0x%0h B 0x%0h",
             ok, bad, `LTSM_A.io_currentState, `LTSM_B.io_currentState);
  end
"""
      val lines = logOf(
        ClkTreeController.simulate(
          TwoDieBringup("slip_in_active", afterTraffic = after)
        )
      )
      show(lines)
      assert(lines.exists(_.contains("TEST PASSED")))
      assert(
        lines.exists(l =>
          l.contains(
            "after the slip in ACTIVE: completed 1, 8 words read back wrong; LTSM A 0x17 B 0x17"
          )
        )
      )
    }
  }
}
