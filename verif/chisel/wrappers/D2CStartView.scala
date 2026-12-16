/*
  The four Data to Clock requesters, with their params driven from patternType
  the way MBTrainSM drives them. Each requester's whole IO is a port, so the
  sideband and the pattern writer or reader stay free.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy._
import edu.berkeley.cs.uciedigital.sideband.SidebandParams

class D2CStartView extends RawModule {
  override def desiredName = "D2CStartView"

  val afe = AfeParams()
  val sb = SidebandParams()

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val txptDut = Module(new TxD2CPointTestRequester(afe, sb))
    val txewDut = Module(new TxD2CEyeWidthSweepRequester(afe, sb))
    val rxptDut = Module(new RxD2CPointTestRequester(afe, sb))
    val rxewDut = Module(new RxD2CEyeWidthSweepRequester(afe, sb))

    def expose[T <: Data](name: String, io: T): T = {
      val p = IO(chiselTypeOf(io)).suggestName(name)
      p <> io
      p
    }
    expose("txpt", txptDut.io)
    expose("txew", txewDut.io)
    expose("rxpt", rxptDut.io)
    expose("rxew", rxewDut.io)

    // MBTrainSM's pattern params, which follow its live patternType
    for (
      (pt, params) <- Seq(
        txptDut.io.patternType -> txptDut.io.linkTrainingParameters,
        txewDut.io.patternType -> txewDut.io.linkTrainingParameters,
        rxptDut.io.patternType -> rxptDut.io.linkTrainingParameters,
        rxewDut.io.patternType -> rxewDut.io.linkTrainingParameters
      )
    ) {
      params.dataPattern := LinkOperationParameters.dataPatternFor(pt)
      params.burstCount := LinkOperationParameters.burstCountFor(pt)
      params.idleCount := 0.U
      params.iterationCount := 1.U
      params.patternMode := 0.U
    }
  }
}
