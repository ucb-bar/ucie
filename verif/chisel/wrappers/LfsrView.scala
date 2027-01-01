package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util._
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy._
import edu.berkeley.cs.uciedigital.utils.GroupSteppedLFSR

/** Both scrambler LFSRs for every Lane, with each Lane's state as an output.
  * The TX scrambler advances by a whole word, the RX descrambler by a number of
  * groups.
  */
class LfsrView(afe: AfeParams) extends RawModule {
  override def desiredName = "LfsrView"

  private val lanes = afe.mbLanes
  private val ui = afe.mbSerializerRatio
  private val groupUi = ValidFraming.GroupUI
  private val groups = ui / groupUi
  private val width = UcieLFSR.lfsrWidth

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val tx_step = IO(Input(UInt(lanes.W)))
  val tx_groups = IO(Input(UInt(log2Ceil(groups + 1).W)))
  val tx_reset = IO(Input(UInt(lanes.W)))
  val tx_out = IO(Output(UInt((lanes * ui).W)))
  val tx_state = IO(Output(UInt((lanes * width).W)))
  val rx_steps = IO(Input(UInt(log2Ceil(groups + 1).W)))
  val rx_reset = IO(Input(Bool()))
  val rx_out = IO(Output(UInt((lanes * ui).W)))
  val rx_state = IO(Output(UInt((lanes * width).W)))

  withClockAndReset(clk, rst.asAsyncReset) {
    val tx = Module(new UcieLFSR(afe))
    tx.io.increment := tx_step.asBools
    tx.io.groups := tx_groups
    tx.io.resetLfsr := tx_reset.asBools
    tx_out := tx.io.lfsrOutput.asUInt
    tx_state := VecInit(
      tx.lfsr.map(l => BoringUtils.tapAndRead(l.stateReg))
    ).asUInt

    // One for each Lane, as in MainbandRxDescrambler
    val rx = Seq.tabulate(lanes) { lane =>
      Module(
        new GroupSteppedLFSR(
          seed = UcieLFSR.seedFor(lane),
          lfsrWidth = width,
          groupWidth = groupUi,
          maxGroups = groups,
          polynomial = UcieLFSR.polynomial
        )
      )
    }
    rx.foreach { l =>
      l.io.steps := rx_steps
      l.io.resetLfsr := rx_reset
    }
    rx_out := VecInit(rx.map(_.io.lfsrOutput)).asUInt
    rx_state := VecInit(rx.map(l => BoringUtils.tapAndRead(l.stateReg))).asUInt
  }
}
