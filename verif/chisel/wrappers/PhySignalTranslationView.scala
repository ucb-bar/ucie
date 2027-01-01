package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.experimental.noPrefix
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.phy.{RxLaneDigitalCtlIO, TxLaneDigitalCtlIO}
import edu.berkeley.cs.uciedigital.tilelink.PhySignalTranslation

/** PhySignalTranslation as UcieTL builds it, on the receive clock.
  *
  * Each tile control field is packed over the Lanes in the PHY's order, which
  * is Data, Valid, Track and the two clock Lanes. Lane i is at bit offset i
  * times the width of the field.
  */
class PhySignalTranslationView(afe: AfeParams) extends RawModule {
  override def desiredName = "PhySignalTranslationView"

  val n = afe.mbLanes
  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val dut = Module(new PhySignalTranslation(n, afe))
  dut.io.rxClock := clk

  // Bool from the PHY, in step with the clock
  dut.io.rxReset := rst

  // Port has the given name, not one from what it connects to
  def in[T <: Data](name: String, t: T): T =
    noPrefix(IO(Input(t)).suggestName(name))
  def out[T <: Data](name: String, t: T): T =
    noPrefix(IO(Output(t)).suggestName(name))

  // The controller's side
  val lanes = dut.io.analog.lanes
  dut.io.ctlSel := in("ctl_sel", Bool())
  dut.io.txEqFromPhyTest := in("eq_from_phytest", Bool())
  dut.io.rxTermFromPhyTest := in("term_from_phytest", Bool())
  dut.io.rxTermFromRateTable := in("term_from_rate_table", Bool())
  dut.io.rxTermCode := in("term_code", UInt(dut.io.rxTermCode.getWidth.W))
  lanes.mbTxDataEn := in("tx_data_en", UInt(n.W)).asBools
  lanes.mbTxValidEn := in("tx_valid_en", Bool())
  lanes.mbTxTrackEn := in("tx_track_en", Bool())
  lanes.mbTxClkEn := in("tx_clk_en", Bool())
  lanes.mbRxDataEn := in("rx_data_en", UInt(n.W)).asBools
  lanes.mbRxValidEn := in("rx_valid_en", Bool())
  lanes.mbRxTrackEn := in("rx_track_en", Bool())
  lanes.mbRxClkEn := in("rx_clk_en", Bool())
  lanes.sbTxDataEn := false.B
  lanes.sbTxClkEn := false.B
  lanes.sbRxDataEn := false.B
  lanes.sbRxClkEn := false.B
  dut.io.analog.doElectricalIdleTx := in("idle_tx", Bool())
  dut.io.analog.doElectricalIdleRx := in("idle_rx", Bool())
  dut.io.analog.txEqEnable := in("eq_en", Bool())
  dut.io.analog.rxTermEnable := in("term_en", Bool())
  dut.io.analog.freqSel := 0.U.asTypeOf(dut.io.analog.freqSel)
  dut.io.analog.freqReq := in("freq_req", Bool())
  out("freq_ack", Bool()) := dut.io.analog.freqAck
  dut.io.pllLock := in("pll_lock_in", Bool())
  out("pll_lock_out", Bool()) := dut.io.analog.pllLock

  // Clock switch for REPAIRCLK passes unchanged
  dut.io.analog.rxClkFromTxQReq := in("rx_clk_from_txq_req_in", Bool())
  out("rx_clk_from_txq_req_out", Bool()) := dut.io.rxClkFromTxQReq
  dut.io.rxClkFromTxQAck := in("rx_clk_from_txq_ack_in", Bool())
  out("rx_clk_from_txq_ack_out", Bool()) := dut.io.analog.rxClkFromTxQAck

  // Mainband words, with the Lanes side by side
  val w = afe.mbSerializerRatio
  dut.io.mbTx.data := in("mb_tx_data", UInt((n * w).W))
    .asTypeOf(dut.io.mbTx.data)
  dut.io.mbTx.valid := in("mb_tx_valid", UInt(w.W))
  dut.io.mbTx.trk := in("mb_tx_trk", UInt(w.W))
  dut.io.mbTx.clkP := in("mb_tx_clkp", UInt(w.W))
  dut.io.mbTx.clkN := in("mb_tx_clkn", UInt(w.W))
  out("phy_tx_data", UInt((n * w).W)) := dut.io.phyTx.data.asUInt
  out("phy_tx_valid", UInt(w.W)) := dut.io.phyTx.valid
  out("phy_tx_track", UInt(w.W)) := dut.io.phyTx.track
  out("phy_tx_clkp", UInt(w.W)) := dut.io.phyTx.clkp
  out("phy_tx_clkn", UInt(w.W)) := dut.io.phyTx.clkn

  dut.io.phyRx.data := in("phy_rx_data", UInt((n * w).W))
    .asTypeOf(dut.io.phyRx.data)
  dut.io.phyRx.valid := in("phy_rx_valid", UInt(w.W))
  dut.io.phyRx.track := in("phy_rx_track", UInt(w.W))

  // Clock repair detectors turn the words of the P clock Lane and Track
  // into RCKP, RCKN and RTRK
  dut.io.phyRx.clkp := in("phy_rx_clkp", UInt(w.W))
  out("mb_rx_data", UInt((n * w).W)) := dut.io.mbRx.data.asUInt
  out("mb_rx_valid", UInt(w.W)) := dut.io.mbRx.valid
  out("mb_rx_trk", UInt(w.W)) := dut.io.mbRx.trk
  out("mb_rx_clkp", UInt(w.W)) := dut.io.mbRx.clkP
  out("mb_rx_clkn", UInt(w.W)) := dut.io.mbRx.clkN

  // Tile controls. The fields that the controller may gate are separate, and
  // the rest of each Lane is one word.
  val slots = n + 4
  val txIn = Wire(Vec(slots, new TxLaneDigitalCtlIO))
  val rxIn = Wire(Vec(slots, new RxLaneDigitalCtlIO))
  dut.io.txctlIn := txIn
  dut.io.rxctlIn := rxIn

  // The other fields belong to PhyTest. They are packed with the first one in
  // the high bits, and unpacked in the same order.
  private val txGated = Set("ENP", "ENN", "ENP_EQ", "ENN_EQ")
  def txFields(c: TxLaneDigitalCtlIO): Seq[Data] =
    c.tile.elements.toSeq.filterNot(e => txGated(e._1)).map(_._2) ++
      c.elements.toSeq.filter(_._1 != "tile").map(_._2)
  def txRest(c: TxLaneDigitalCtlIO): UInt = Cat(txFields(c).map(_.asUInt))
  val restW = txRest(txIn(0)).getWidth
  def packed(name: String, ws: Int)(f: Int => UInt): Unit =
    out(name, UInt((slots * ws).W)) := VecInit((0 until slots).map(f)).asUInt

  val enpW = txIn(0).tile.ENP.getWidth
  val eqW = txIn(0).tile.ENP_EQ.getWidth
  val enpIn = in("tx_enp_in", UInt((slots * enpW).W))
  val ennIn = in("tx_enn_in", UInt((slots * enpW).W))
  val enpEqIn = in("tx_enp_eq_in", UInt((slots * eqW).W))
  val ennEqIn = in("tx_enn_eq_in", UInt((slots * eqW).W))
  val restIn = in("tx_rest_in", UInt((slots * restW).W))
  for (i <- 0 until slots) {
    txIn(i).tile.ENP := enpIn(enpW * i + enpW - 1, enpW * i)
    txIn(i).tile.ENN := ennIn(enpW * i + enpW - 1, enpW * i)
    txIn(i).tile.ENP_EQ := enpEqIn(eqW * i + eqW - 1, eqW * i)
    txIn(i).tile.ENN_EQ := ennEqIn(eqW * i + eqW - 1, eqW * i)
    val r = restIn(restW * i + restW - 1, restW * i)
    txFields(txIn(i)).foldRight(0) { (f, lsb) =>
      val fw = f.getWidth
      f := r(lsb + fw - 1, lsb).asTypeOf(f)
      lsb + fw
    }
  }
  val txOut = dut.io.txctlOut
  packed("tx_enp_out", enpW)(i => txOut(i).tile.ENP)
  packed("tx_enn_out", enpW)(i => txOut(i).tile.ENN)
  packed("tx_enp_eq_out", eqW)(i => txOut(i).tile.ENP_EQ)
  packed("tx_enn_eq_out", eqW)(i => txOut(i).tile.ENN_EQ)
  packed("tx_rest_out", restW)(i => txRest(txOut(i)))

  // Termination legs are separate, and the rest of each Rx Lane is one
  // word. Packing and unpacking use this order.
  def rxFields(c: RxLaneDigitalCtlIO): Seq[Data] =
    c.tile.elements.toSeq.filter(_._1 != "RES_ON").map(_._2) ++
      c.elements.toSeq.filter(_._1 != "tile").map(_._2)
  def rxRest(c: RxLaneDigitalCtlIO): UInt = Cat(rxFields(c).map(_.asUInt))
  val resW = rxIn(0).tile.RES_ON.getWidth
  val rxRestW = rxIn(0).getWidth - resW
  val resIn = in("rx_res_on_in", UInt((slots * resW).W))
  val rxRestIn = in("rx_rest_in", UInt((slots * rxRestW).W))
  for (i <- 0 until slots) {
    rxIn(i).tile.RES_ON := resIn(resW * i + resW - 1, resW * i)
    val r = rxRestIn(rxRestW * i + rxRestW - 1, rxRestW * i)
    rxFields(rxIn(i)).foldRight(0) { (f, lsb) =>
      val fw = f.getWidth
      f := r(lsb + fw - 1, lsb).asTypeOf(f)
      lsb + fw
    }
  }
  val rxOut = dut.io.rxctlOut
  packed("rx_res_on_out", resW)(i => rxOut(i).tile.RES_ON)
  packed("rx_rest_out", rxRestW)(i => rxRest(rxOut(i)))
}
