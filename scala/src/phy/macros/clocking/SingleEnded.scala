package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.util._

class ClkRxIO extends Bundle {
  val Vin = Input(Clock())
  val Vout = Output(Clock())
}

/** Which clock receiver a single-ended clock bump lands on. Both kinds are
  * `clock_receiver_v2`: an ESD clamp, an AC-coupled terminated receiver and
  * four inverter stages, so it does not invert.
  */
sealed abstract class ClkRxKind(val cellName: String)

object ClkRxKind {

  /** For the high-speed bypass clock. */
  case object HighSpeed extends ClkRxKind("clock_receiver_v2")

  /** For 100 MHz to 1 GHz. */
  case object LowSpeed extends ClkRxKind("clock_receiver_v2")
}

// Port and module names match the analog cell; the VDD/VSS pins are
// connected by the physical flow.
class ClkRx(kind: ClkRxKind)(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new ClkRxIO)

  override val desiredName = kind.cellName

  if (includeDefaultModels) {
    addResource(s"/vsrc/${kind.cellName}.v")
  }
}

/** Which netlist the lane clock distribution network is.
  *
  * The PHY instantiates the netlist as a blackbox, so a physical design can
  * swap the behavioral model for the network it actually builds, and keep that
  * network's technology out of this repository. Such a layout lives in the
  * physical design's own project:
  *
  *   - Its module has the port list of `ucie_clk_dist_network.sv`, and delivers
  *     every lane and bypass clock with the behavioral model's polarity.
  *   - It has the model's RX clock gate, `clk_sync_gate_rst` as `rx_gate`,
  *     after the RX clock mux.
  *   - Its resources are classpath paths, so they can be in any project on the
  *     classpath.
  *   - It is a case class or case object: layouts are compared as part of
  *     `UcieTLParams`.
  */
trait ClkDistLayout {

  /** The netlist module's name. */
  def moduleName: String

  /** The Verilog the netlist needs: its own source, and its cells' models. */
  def resources(includeDefaultModels: Boolean): Seq[String]
}

object ClkDistLayout {

  /** The behavioral model: every lane clock is an `assign` of its source, the
    * RX ones past the RX clock gate. What simulation uses, and what a UCIe
    * instance with no physical clock tree gets.
    */
  case object Behavioral extends ClkDistLayout {
    val moduleName = "ucie_clk_dist_network"
    def resources(includeDefaultModels: Boolean) =
      if (includeDefaultModels)
        Seq("/vsrc/ucie_clk_dist_network.sv", "/vsrc/clk_sync_gate_rst.v")
      else Seq()
  }
}

class ClkDistNetworkIO(numLanes: Int = 16) extends Bundle {
  // In-phase TX clock, distributed to the data, valid, and track lanes.
  val txClk = Input(Clock())
  // Quadrature TX clock, distributed to the two forwarded-clock lanes so that
  // the transmitted clock lands in the center of the data eye.
  val txClkQ = Input(Clock())

  val txClkDivClk = Output(Clock())
  val rxClkDivClk = Output(Clock())

  // The forwarded clock off the P clock lane's tap. The RX clock is this, or
  // TxClkQ when `rxClkFromTxQ` is set, through a clock mux at the RX tree's
  // root; it goes to every RX lane, the P clock lane's deserializer included.
  val rxClk = Input(Clock())
  val rxClkFromTxQ = Input(Bool())
  // The RX clock gate, after the mux: its enable, which it synchronizes to the
  // clock it gates, and its reset, active high and asynchronous.
  val rxClkGateEn = Input(Bool())
  val rxClkGateRst = Input(Bool())
  // Every lane clock is single-ended; each TX tile makes its own complement.
  val txLaneClk = Output(Vec(numLanes + 4, Clock()))
  val rxLaneClk = Output(Vec(numLanes + 3, Clock()))

  // The tester's own lanes, off the in-phase TX clock: the TX data debug lane,
  // the loopback transmitter, and the loopback receiver, in that order. The
  // tree delivers them as close to the PHY's lanes as the debug bumps' distance
  // allows. The TX data debug lane can take the PSIJ trainer PLL instead.
  val testTxLaneClk = Output(Vec(ClkDistNetwork.numTestLanes, Clock()))

  // The clocking tile's two bypass clocks, each from its own bump's clock
  // receiver. A physical network may buffer either.
  val bypassClk = Input(Clock())
  val digitalBypassClk = Input(Clock())
  val tileBypassClk = Output(Clock())
  val tileDigitalBypassClk = Output(Clock())
  // The sideband bypass and reference clocks, from their receivers into the
  // tile the same way.
  val sidebandBypassClk = Input(Clock())
  val refClk = Input(Clock())
  val tileSidebandBypassClk = Output(Clock())
  val tileRefClk = Output(Clock())
  // The clocking tile's PLL outputs, through the network so it can buffer
  // each: each PLL's output to the TX clock generator and both dividers.
  val pll8Clk = Input(Clock())
  val pll12Clk = Input(Clock())
  val tileTxClkGenPll8Clk = Output(Clock())
  val tileTxClkGenPll12Clk = Output(Clock())
  val tilePhyTestDivPll8Clk = Output(Clock())
  val tilePhyTestDivPll12Clk = Output(Clock())
  val tileSbDivPll8Clk = Output(Clock())
  val tileSbDivPll12Clk = Output(Clock())
  // The tile's own clocks between its macros, which the network only senses.
  val txClkGenTxClk = Input(Clock())
  val txClkGenTxClkQ = Input(Clock())
  val txDelayLineVout = Input(Clock())

  // The tester's observation dividers, which sit outside the network: the
  // quadrature TX clock into the one that divides it by 16, and each global
  // divider's output (`txClkDiv16`, `rxClkDiv16`) into the one that takes it
  // to a divide by 256.
  val txClkQDebugDivClk = Output(Clock())
  val txDebugDivClk = Output(Clock())
  val rxDebugDivClk = Output(Clock())
  // The TX global divider's output on into the digital, the TX word clock:
  // buffered beside the divider, so the divider drives no long wire.
  val txWordClk = Output(Clock())
  // What comes back out of them.
  val txClkQDiv16 = Input(Clock())
  val txClkDiv16 = Input(Clock())
  val txClkDiv256 = Input(Clock())
  val rxClkDiv16 = Input(Clock())
  val rxClkDiv256 = Input(Clock())

  // The PSIJ tracker's reference, on a PHY that has one: the RX clock from the
  // tree's root, before any repeater, into a divide by 16, and back out to the
  // tracker. The tracker is in its lane's tile and runs its replica on that
  // lane's clock. A PHY without a tracker ties `psijTrackerRefDiv16` low.
  val psijTrackerRefDivClk = Output(Clock())
  val psijTrackerRefDiv16 = Input(Clock())
  val psijTrackerRefClk = Output(Clock())

  // The PSIJ trainer PLL's clocks, on a PHY that has one: the reference clock
  // into it, and its output to its observation divider (a divide by 16) and
  // to the TX data debug lane. The lane takes TxClk, or this with
  // `txDebugClkFromPsijPll` set, through a clock mux in the network. A PHY
  // without the PLL ties `psijPllClk` and `psijPllDiv16` low.
  val psijPllRefClk = Output(Clock())
  val psijPllClk = Input(Clock())
  val psijPllDebugDivClk = Output(Clock())
  val psijPllDiv16 = Input(Clock())
  val txDebugClkFromPsijPll = Input(Bool())

  // The clocks the tester's two observation muxes take from the network, one
  // buffered branch per mux, so no wire out to a mux loads a root.
  val muxTxClkQDiv16 = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val muxPsijPllDiv16 = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val muxDigitalBypassClk = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val muxSidebandBypassClk = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val muxRefClk = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val muxTxClkDiv256 = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val muxRxClkDiv256 = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
}

object ClkDistNetwork {
  val numTestLanes = 3

  /** The tester's observation muxes, each with a pad driver and bump. */
  val numDebugMuxes = 2
}

class ClkDistNetwork(layout: ClkDistLayout = ClkDistLayout.Behavioral)(implicit
    includeDefaultModels: Boolean = false
) extends RawModule {
  val io = IO(new ClkDistNetworkIO)

  val verilogBlackBox = Module(new VerilogClkDistNetwork(layout))
  verilogBlackBox.io.txClk := io.txClk
  verilogBlackBox.io.txClkQ := io.txClkQ
  io.txClkDivClk := verilogBlackBox.io.txClkDivClk
  io.rxClkDivClk := verilogBlackBox.io.rxClkDivClk
  verilogBlackBox.io.rxClk := io.rxClk
  verilogBlackBox.io.rxClkFromTxQ := io.rxClkFromTxQ
  verilogBlackBox.io.rxClkGateEn := io.rxClkGateEn
  verilogBlackBox.io.rxClkGateRst := io.rxClkGateRst
  io.txLaneClk := verilogBlackBox.io.txLaneClk.asTypeOf(io.txLaneClk)
  io.rxLaneClk := verilogBlackBox.io.rxLaneClk.asTypeOf(io.rxLaneClk)
  io.testTxLaneClk := verilogBlackBox.io.testTxLaneClk
    .asTypeOf(io.testTxLaneClk)
  verilogBlackBox.io.bypassClk := io.bypassClk
  verilogBlackBox.io.digitalBypassClk := io.digitalBypassClk
  io.tileBypassClk := verilogBlackBox.io.tileBypassClk
  io.tileDigitalBypassClk := verilogBlackBox.io.tileDigitalBypassClk
  verilogBlackBox.io.sidebandBypassClk := io.sidebandBypassClk
  verilogBlackBox.io.refClk := io.refClk
  io.tileSidebandBypassClk := verilogBlackBox.io.tileSidebandBypassClk
  io.tileRefClk := verilogBlackBox.io.tileRefClk
  verilogBlackBox.io.pll8Clk := io.pll8Clk
  verilogBlackBox.io.pll12Clk := io.pll12Clk
  io.tileTxClkGenPll8Clk := verilogBlackBox.io.tileTxClkGenPll8Clk
  io.tileTxClkGenPll12Clk := verilogBlackBox.io.tileTxClkGenPll12Clk
  io.tilePhyTestDivPll8Clk := verilogBlackBox.io.tilePhyTestDivPll8Clk
  io.tilePhyTestDivPll12Clk := verilogBlackBox.io.tilePhyTestDivPll12Clk
  io.tileSbDivPll8Clk := verilogBlackBox.io.tileSbDivPll8Clk
  io.tileSbDivPll12Clk := verilogBlackBox.io.tileSbDivPll12Clk
  verilogBlackBox.io.txClkGenTxClk := io.txClkGenTxClk
  verilogBlackBox.io.txClkGenTxClkQ := io.txClkGenTxClkQ
  verilogBlackBox.io.txDelayLineVout := io.txDelayLineVout

  io.txClkQDebugDivClk := verilogBlackBox.io.txClkQDebugDivClk
  io.txDebugDivClk := verilogBlackBox.io.txDebugDivClk
  io.txWordClk := verilogBlackBox.io.txWordClk
  io.rxDebugDivClk := verilogBlackBox.io.rxDebugDivClk
  verilogBlackBox.io.txClkQDiv16 := io.txClkQDiv16
  verilogBlackBox.io.txClkDiv16 := io.txClkDiv16
  verilogBlackBox.io.txClkDiv256 := io.txClkDiv256
  verilogBlackBox.io.rxClkDiv16 := io.rxClkDiv16
  verilogBlackBox.io.rxClkDiv256 := io.rxClkDiv256

  io.psijTrackerRefDivClk := verilogBlackBox.io.psijTrackerRefDivClk
  verilogBlackBox.io.psijTrackerRefDiv16 := io.psijTrackerRefDiv16
  io.psijTrackerRefClk := verilogBlackBox.io.psijTrackerRefClk
  io.psijPllRefClk := verilogBlackBox.io.psijPllRefClk
  verilogBlackBox.io.psijPllClk := io.psijPllClk
  io.psijPllDebugDivClk := verilogBlackBox.io.psijPllDebugDivClk
  verilogBlackBox.io.psijPllDiv16 := io.psijPllDiv16
  verilogBlackBox.io.txDebugClkFromPsijPll := io.txDebugClkFromPsijPll

  io.muxTxClkQDiv16 := verilogBlackBox.io.muxTxClkQDiv16.asTypeOf(
    io.muxTxClkQDiv16
  )
  io.muxPsijPllDiv16 := verilogBlackBox.io.muxPsijPllDiv16.asTypeOf(
    io.muxPsijPllDiv16
  )
  io.muxDigitalBypassClk := verilogBlackBox.io.muxDigitalBypassClk
    .asTypeOf(io.muxDigitalBypassClk)
  io.muxSidebandBypassClk := verilogBlackBox.io.muxSidebandBypassClk
    .asTypeOf(io.muxSidebandBypassClk)
  io.muxRefClk := verilogBlackBox.io.muxRefClk.asTypeOf(io.muxRefClk)
  io.muxTxClkDiv256 := verilogBlackBox.io.muxTxClkDiv256.asTypeOf(
    io.muxTxClkDiv256
  )
  io.muxRxClkDiv256 := verilogBlackBox.io.muxRxClkDiv256.asTypeOf(
    io.muxRxClkDiv256
  )
}

class VerilogClkDistNetwork(layout: ClkDistLayout)(implicit
    includeDefaultModels: Boolean = false
) extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {
    val txClk = Input(Clock())
    val txClkQ = Input(Clock())

    val txClkDivClk = Output(Clock())
    val rxClkDivClk = Output(Clock())

    val rxClk = Input(Clock())
    val rxClkFromTxQ = Input(Bool())
    val rxClkGateEn = Input(Bool())
    val rxClkGateRst = Input(Bool())
    val txLaneClk = Output(UInt(20.W))
    val rxLaneClk = Output(UInt(19.W))

    val testTxLaneClk = Output(UInt(ClkDistNetwork.numTestLanes.W))

    val bypassClk = Input(Clock())
    val digitalBypassClk = Input(Clock())
    val tileBypassClk = Output(Clock())
    val tileDigitalBypassClk = Output(Clock())
    val sidebandBypassClk = Input(Clock())
    val refClk = Input(Clock())
    val tileSidebandBypassClk = Output(Clock())
    val tileRefClk = Output(Clock())
    val pll8Clk = Input(Clock())
    val pll12Clk = Input(Clock())
    val tileTxClkGenPll8Clk = Output(Clock())
    val tileTxClkGenPll12Clk = Output(Clock())
    val tilePhyTestDivPll8Clk = Output(Clock())
    val tilePhyTestDivPll12Clk = Output(Clock())
    val tileSbDivPll8Clk = Output(Clock())
    val tileSbDivPll12Clk = Output(Clock())
    val txClkGenTxClk = Input(Clock())
    val txClkGenTxClkQ = Input(Clock())
    val txDelayLineVout = Input(Clock())

    val txClkQDebugDivClk = Output(Clock())
    val txDebugDivClk = Output(Clock())
    val rxDebugDivClk = Output(Clock())
    val txWordClk = Output(Clock())
    val txClkQDiv16 = Input(Clock())
    val txClkDiv16 = Input(Clock())
    val txClkDiv256 = Input(Clock())
    val rxClkDiv16 = Input(Clock())
    val rxClkDiv256 = Input(Clock())

    val psijTrackerRefDivClk = Output(Clock())
    val psijTrackerRefDiv16 = Input(Clock())
    val psijTrackerRefClk = Output(Clock())
    val psijPllRefClk = Output(Clock())
    val psijPllClk = Input(Clock())
    val psijPllDebugDivClk = Output(Clock())
    val psijPllDiv16 = Input(Clock())
    val txDebugClkFromPsijPll = Input(Bool())

    val muxTxClkQDiv16 = Output(UInt(ClkDistNetwork.numDebugMuxes.W))
    val muxPsijPllDiv16 = Output(UInt(ClkDistNetwork.numDebugMuxes.W))
    val muxDigitalBypassClk = Output(UInt(ClkDistNetwork.numDebugMuxes.W))
    val muxSidebandBypassClk = Output(UInt(ClkDistNetwork.numDebugMuxes.W))
    val muxRefClk = Output(UInt(ClkDistNetwork.numDebugMuxes.W))
    val muxTxClkDiv256 = Output(UInt(ClkDistNetwork.numDebugMuxes.W))
    val muxRxClkDiv256 = Output(UInt(ClkDistNetwork.numDebugMuxes.W))
  })

  override val desiredName = layout.moduleName

  layout.resources(includeDefaultModels).foreach(addResource)
}
