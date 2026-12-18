/*
  Every verification target by name. Names must match verif/targets.txt,
  which Mill reads to make one target module per entry.
 */

package edu.berkeley.cs.uciedigital.verif

import edu.berkeley.cs.uciedigital.logphy.{
  AfeParams,
  MainbandClockWaveform,
  MainbandRxDescrambler
}
import edu.berkeley.cs.uciedigital.phy.{RxLaneDigitalCtlIO, TxLaneDigitalCtlIO}
import edu.berkeley.cs.uciedigital.rdi.RdiParams
import edu.berkeley.cs.uciedigital.sideband.SidebandParams

object Targets {
  val all: Map[String, Target] = Map(
    "mainband_tx_controller" -> mainbandTxController,
    "mainband_rx_controller" -> mainbandRxController(asyncHistoryClear = false),
    "mainband_rx_controller_async" ->
      mainbandRxController(asyncHistoryClear = true),
    "mainband_rx_aligner" -> mainbandRxAligner,
    "mainband_clock_waveform" -> mainbandClockWaveform,
    "mainband_tx_domain" -> mainbandTxDomain(separate = false),
    "mainband_tx_domain_sep" -> mainbandTxDomain(separate = true),
    "mainband_tx_domain_training" -> mainbandTxDomain(separate = false),
    "mainband_rx_domain" -> mainbandRxDomain(separate = false),
    "mainband_rx_domain_sep" -> mainbandRxDomain(separate = true),
    "mainband_rx_descrambler" -> mainbandRxDescrambler,
    "pattern_writer" -> patternWriter,
    "pattern_reader" -> patternReader,
    "pattern_reader_cross" -> patternReaderCross,
    "pattern_writer_cross" -> patternWriterCross,
    "scrambler_reset_crossing" -> scramblerResetCrossing,
    "lfsr" -> lfsr,
    "sb_init" -> sbInit,
    "train_error" -> trainError,
    "phy_retrain_handshake" -> phyRetrainHandshake,
    "runtime_recal" -> runtimeRecal,
    "runtime_recal_requester" -> runtimeRecalRequester,
    "link_training_sm" -> linkTrainingSm,
    "trainer" -> trainer,
    "mbtrain" -> mbTrain,
    "d2c_start" -> d2cStart,
    "mbinit" -> mbInit,
    "tx_d2c_responder" -> txD2CResponder,
    "rdi_fdi_handshakes" -> rdiFdiHandshakes,
    "mainband_resets" -> mainbandResets,
    "d2c_engines" -> d2cEngines,
    "phy_signal_translation" -> phySignalTranslation,
    "logical_phy" -> logicalPhy
  )

  // The default logphy build. The lane map code is an input, so this one
  // build covers x16, x8 and x4.
  private def mainbandTxController = {
    val afe = AfeParams()
    val rdi = RdiParams(64, 32)
    Target(
      gen = () => new wrappers.MainbandTxView(afe, rdi),
      top = "MainbandTxView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "N_BYTES" -> rdi.nBytes
      )
    )
  }

  // The single-clock build keeps the framing history in a register. The
  // divided-clock build clears it asynchronously, so each gets a target.
  private def mainbandRxController(asyncHistoryClear: Boolean) = {
    val afe = AfeParams()
    val rdi = RdiParams(64, 32)
    Target(
      gen = () => new wrappers.MainbandRxView(afe, rdi, asyncHistoryClear),
      top = "MainbandRxView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "N_BYTES" -> rdi.nBytes,
        "ASYNC_CLEAR" -> (if (asyncHistoryClear) 1 else 0)
      )
    )
  }

  // The TX domain as the chip builds it (separate) and as the tests do
  private def mainbandTxDomain(separate: Boolean) = {
    val afe = AfeParams()
    val rdi = RdiParams(64, 32)
    Target(
      gen = () => new wrappers.MainbandTxDomainView(afe, rdi, separate),
      top = "MainbandTxDomainView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "N_BYTES" -> rdi.nBytes,
        "POSTAMBLE_WORDS_W" -> MainbandClockWaveform.postambleWordsWidth
      )
    )
  }

  // The RX domain as the chip builds it (separate) and as the tests do
  private def mainbandRxDomain(separate: Boolean) = {
    val afe = AfeParams()
    val rdi = RdiParams(64, 32)
    Target(
      gen = () => new wrappers.MainbandRxDomainView(afe, rdi, separate),
      top = "MainbandRxDomainView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "N_BYTES" -> rdi.nBytes,
        "SEPARATE" -> (if (separate) 1 else 0)
      )
    )
  }

  private def mainbandClockWaveform = {
    val afe = AfeParams()
    Target(
      gen = () => new wrappers.MainbandClockWaveformView(afe),
      top = "MainbandClockWaveformView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "POSTAMBLE_WORDS_W" -> MainbandClockWaveform.postambleWordsWidth
      )
    )
  }

  private def patternWriter = {
    val afe = AfeParams()
    Target(
      gen = () => new wrappers.PatternWriterView(afe),
      top = "PatternWriterView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio
      )
    )
  }

  private def patternReader = {
    val afe = AfeParams()
    Target(
      gen = () => new wrappers.PatternReaderView(afe),
      top = "PatternReaderView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio
      )
    )
  }

  // A short park timeout keeps the parked case within proof depth. The
  // timeout is the only place the host uses the ratio.
  private def patternReaderCross = {
    val afe = AfeParams(mbSerializerRatio = 8)
    Target(
      gen = () => new wrappers.PatternReaderCrossView(afe),
      top = "PatternReaderCrossView",
      clocks = Seq("clk", "rx_clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio
      )
    )
  }

  private def patternWriterCross = {
    val afe = AfeParams()
    Target(
      gen = () => new wrappers.PatternWriterCrossView,
      top = "PatternWriterCrossView",
      clocks = Seq("clk", "tx_clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio
      )
    )
  }

  // The descrambler alone, with free inputs
  private def mainbandRxDescrambler = {
    val afe = AfeParams()
    val groupUi = edu.berkeley.cs.uciedigital.logphy.ValidFraming.GroupUI
    Target(
      gen = () => new MainbandRxDescrambler(afe),
      top = "MainbandRxDescrambler",
      clocks = Seq("clock"),
      resets = Seq("reset"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "GROUP_UI" -> groupUi
      )
    )
  }

  private def lfsr = {
    val afe = AfeParams()
    val groupUi = edu.berkeley.cs.uciedigital.logphy.ValidFraming.GroupUI
    Target(
      gen = () => new wrappers.LfsrView(afe),
      top = "LfsrView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "GROUP_UI" -> groupUi,
        "GROUPS" -> afe.mbSerializerRatio / groupUi
      )
    )
  }

  private def scramblerResetCrossing = Target(
    gen = () => new wrappers.ScramblerResetCrossingView,
    top = "ScramblerResetCrossingView",
    clocks = Seq("clk", "tx_clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  // A 3 cycle millisecond keeps whole on and off periods within proof depth,
  // and is not a power of two, so the wrap is checked too.
  private def sbInit = {
    val oneMs = 3
    Target(
      gen = () => new wrappers.SBInitView(oneMs),
      top = "SBInitView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("ONE_MS" -> oneMs)
    )
  }

  private def trainError = Target(
    gen = () => new wrappers.TrainErrorView,
    top = "TrainErrorView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def phyRetrainHandshake = Target(
    gen = () => new wrappers.PhyRetrainView,
    top = "PhyRetrainView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def mbTrain = Target(
    gen = () => new wrappers.MBTrainView,
    top = "MBTrainView",
    clocks = Seq("clk"),
    resets = Seq("por"),
    params = Seq()
  )

  // The tile control widths come from the PHY, whatever is not gated as one
  // word per lane
  private def phySignalTranslation = {
    val afe = AfeParams()
    val tx = new TxLaneDigitalCtlIO
    val rx = new RxLaneDigitalCtlIO
    val enpW = tx.tile.ENP.getWidth
    val eqW = tx.tile.ENP_EQ.getWidth
    val resW = rx.tile.RES_ON.getWidth
    Target(
      gen = () => new wrappers.PhySignalTranslationView(afe),
      top = "PhySignalTranslationView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "ENP_W" -> enpW,
        "EQ_W" -> eqW,
        "TX_REST_W" -> (tx.getWidth - 2 * enpW - 2 * eqW),
        "RES_W" -> resW,
        "RX_REST_W" -> (rx.getWidth - resW)
      )
    )
  }

  private def d2cStart = Target(
    gen = () => new wrappers.D2CStartView,
    top = "D2CStartView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def d2cEngines = Target(
    gen = () => new wrappers.D2CEnginesView,
    top = "D2CEnginesView",
    clocks = Seq("clk"),
    resets = Seq("por"),
    params = Seq()
  )

  private def runtimeRecal = Target(
    gen = () => new wrappers.RuntimeRecalView,
    top = "RuntimeRecalView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def runtimeRecalRequester = Target(
    gen = () => new wrappers.RuntimeRecalRequesterView,
    top = "RuntimeRecalRequesterView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  // A 24 cycle state timeout keeps SBINIT's 1 ms at 3 cycles, as in sb_init
  private def linkTrainingSm = {
    val timeout = 24
    val sb = SidebandParams(
      trainingTimeoutCycles = timeout,
      resetMinResidencyCycles = 4,
      paramExchTimeoutCycles = timeout,
      lsmRequestTimeoutCycles = timeout,
      remoteRegAccessTimeoutCycles = timeout,
      stallTimeoutCycles = timeout,
      rdiHandshakeTimeoutCycles = timeout,
      clockHandshakeTimeoutCycles = timeout
    )
    Target(
      gen = () => new wrappers.LinkTrainingSMView(sb, AfeParams(), 2),
      top = "LinkTrainingSMView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "STATE_TIMEOUT" -> sb.trainingTimeoutCycles,
        "RESET_RESIDENCY" -> sb.resetMinResidencyCycles
      )
    )
  }

  private def trainer = {
    val afe = AfeParams()
    Target(
      gen = () => new wrappers.TrainerView(afe),
      top = "TrainerView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("MB_LANES" -> afe.mbLanes)
    )
  }

  private def mainbandRxAligner = {
    val afe = AfeParams()
    Target(
      gen = () => new wrappers.MainbandRxAlignerView(afe),
      top = "MainbandRxAlignerView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio
      )
    )
  }

  // One target for all of MBINIT. Both halves share the substate register,
  // leave each substate together and meet in the PARAM resolution.
  private def mbInit = {
    val afe = AfeParams()
    Target(
      gen = () => new wrappers.MBInitView(afe, SidebandParams()),
      top = "MBInitView",
      clocks = Seq("clk"),
      resets = Seq("por"),
      params = Seq("N_LANES" -> afe.mbLanes)
    )
  }

  // The results half of the Transmitter-initiated point test, which MBINIT
  // and MBTRAIN share
  private def txD2CResponder = {
    val afe = AfeParams()
    Target(
      gen = () => new wrappers.TxD2CResponderView(afe, SidebandParams()),
      top = "TxD2CResponderView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("N_LANES" -> afe.mbLanes)
    )
  }

  // A short timeout, so the timeout path is reachable. Its length is a
  // parameter and the rules do not depend on it.
  private def rdiFdiHandshakes = {
    val timeout = 4
    Target(
      gen = () => new wrappers.RdiFdiHandshakesView(timeout),
      top = "RdiFdiHandshakesView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("HS_TIMEOUT" -> timeout)
    )
  }

  // The divided clock build. Its clocks have no fixed ratio to the control
  // clock, so all three run free.
  private def mainbandResets = Target(
    gen = () => new wrappers.MainbandResetsView,
    top = "MainbandResetsView",
    clocks = Seq("clk", "tx_clk", "rx_clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  // LogicalPhy as the chip builds it, with the blocks it joins left out
  private def logicalPhy = {
    val afe = AfeParams()
    Target(
      gen = () => new wrappers.LogicalPhyView(afe),
      top = "LogicalPhyView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("N_LANES" -> afe.mbLanes)
    )
  }
}
