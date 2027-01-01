package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.UcieSettings
import edu.berkeley.cs.uciedigital.logphy._

/** All eight Data to Clock engines, four requesters and four responders. The
  * sideband, the pattern writer or reader, the start and the tuner stay free,
  * so each engine is checked against any remote and any tuner.
  */
class D2CEnginesView(settings: UcieSettings) extends RawModule {
  override def desiredName = "D2CEnginesView"

  import settings.{afeParams => afe, sidebandParams => sb}

  val clk = IO(Input(Clock()))

  // `por` starts the proof. The LTSM resets the engines with every pass through
  // RESET, so `sub_rst` can come at any time. The checker sees both as `rst`.
  val por = IO(Input(Bool()))
  val sub_rst = IO(Input(Bool()))
  val rst = dontTouch(WireDefault(por || sub_rst))

  withClockAndReset(clk, rst.asAsyncReset) {
    val txptDut = Module(new TxD2CPointTestRequester(afe, sb))
    val txewDut = Module(new TxD2CEyeWidthSweepRequester(afe, sb))
    val rxptDut = Module(new RxD2CPointTestRequester(afe, sb))
    val rxewDut = Module(new RxD2CEyeWidthSweepRequester(afe, sb))
    val txptrDut = Module(new TxD2CPointTestResponder(afe, sb))
    val txewrDut = Module(new TxD2CEyeWidthSweepResponder(afe, sb))
    val rxptrDut = Module(new RxD2CPointTestResponder(sb))
    val rxewrDut = Module(new RxD2CEyeWidthSweepResponder(afe, sb))

    def expose[T <: Data](name: String, io: T): T = {
      val p = IO(chiselTypeOf(io)).suggestName(name)
      p <> io
      p
    }
    expose("txpt", txptDut.io)
    expose("txew", txewDut.io)
    expose("rxpt", rxptDut.io)
    expose("rxew", rxewDut.io)
    expose("txptr", txptrDut.io)
    expose("txewr", txewrDut.io)
    expose("rxptr", rxptrDut.io)
    expose("rxewr", rxewrDut.io)
  }
}
