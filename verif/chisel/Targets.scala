package edu.berkeley.cs.uciedigital.verif

import chisel3.{RawModule, RequireAsyncReset}
import chisel3.util.log2Ceil
import edu.berkeley.cs.uciedigital.config.{
  FdiParams,
  LogicalPhyTopParams,
  SidebandParams,
  UcieSettings,
  UcieTiming
}
import edu.berkeley.cs.uciedigital.d2dadapter.D2DSidebandModuleIO
import edu.berkeley.cs.uciedigital.logphy.{
  MainbandClockWaveform,
  MainbandRxDescrambler
}
import edu.berkeley.cs.uciedigital.common.{FlitFormatNumber, FlitParams}
import edu.berkeley.cs.uciedigital.phy.{RxLaneDigitalCtlIO, TxLaneDigitalCtlIO}
import edu.berkeley.cs.uciedigital.regs.{
  DvsecOffsets,
  PhyOffsets,
  PhyVendorOffsets,
  UcieDeviceType,
  UciePackageType,
  UcieRegParams
}
import edu.berkeley.cs.uciedigital.tilelink.{UcieController, UcieTLParams}
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule.LazyModule

/** All verification targets by name. The names must match `verif/targets.txt`,
  * from which Mill makes one target module per entry.
  */
class Targets(settings: UcieSettings) {
  import settings.{
    afeParams => afe,
    fdiParams => fdi,
    rdiParams => rdi,
    sidebandParams => sb,
    resetValues
  }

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
    "mainband_tx_domain_trdy" -> mainbandTxDomain(separate = true),
    "mainband_tx_domain_training_sep" -> mainbandTxDomain(separate = true),
    "mainband_rx_domain" -> mainbandRxDomain(separate = false),
    "mainband_rx_domain_sep" -> mainbandRxDomain(separate = true),
    "mainband_rx_training" -> mainbandRxDomain(separate = false),
    "mainband_rx_training_sep" -> mainbandRxDomain(separate = true),
    "mainband_rx_descrambler" -> mainbandRxDescrambler,
    "pattern_writer" -> patternWriter,
    "pattern_reader" -> patternReader,
    "pattern_reader_cross" -> patternReaderCross(8),
    "pattern_reader_cross_sr32" -> patternReaderCross(32),
    "pattern_writer_cross" -> patternWriterCross,
    "mainband_rx_gate" -> mainbandRxGate(inAdapter = false),
    "scrambler_reset_crossing" -> scramblerResetCrossing,
    "error_crossing" -> errorCrossing,
    "crc_injection" -> crcInjection(separate = false),
    "crc_injection_sep" -> crcInjection(separate = true),
    "link_parity" -> linkParity,
    "parity_negotiation" -> parityNegotiation,
    "lfsr" -> lfsr,
    "sb_init" -> sbInit(oneMs = 5),
    "sb_init_chip" -> sbInit(oneMs = sb.sbInitPhaseCycles),
    "train_error" -> trainError,
    "phy_retrain_handshake" -> phyRetrainHandshake,
    "runtime_recal" -> runtimeRecal,
    "runtime_recal_requester" -> runtimeRecalRequester,
    "link_training_sm" -> linkTrainingSm(retryW = 2),
    "link_training_sm_chip" -> linkTrainingSm(retryW =
      LogicalPhyTopParams.retryW
    ),
    "trainer" -> trainer,
    "mbtrain" -> mbTrain,
    "d2c_start" -> d2cStart,
    "mbinit" -> mbInit,
    "tx_d2c_responder" -> txD2CResponder,
    "rdi_fdi_handshakes" -> rdiFdiHandshakes,
    "rdi_controller" -> rdiController,
    "sideband_interface_node" -> sidebandInterfaceNode,
    "sideband_link_deserializer" -> sidebandLinkDeserializer,
    "sideband_link_deserializer_packet" -> sidebandLinkDeserializer,
    "sideband_link_deserializer_packet_slow" -> sidebandLinkDeserializer,
    "sideband_link_serializer" -> sidebandLinkSerializer,
    "sideband_link_serializer_time" -> sidebandLinkSerializer,
    "sideband_link_node" ->
      partOf(logPhySidebandChannel(credits = 4), "SidebandLinkNode"),
    "sideband_message_exchanger" -> sidebandMessageExchanger,
    "logphy_sideband_channel" -> logPhySidebandChannel(credits = 4),
    "logphy_sideband_channel_full_credits" ->
      logPhySidebandChannel(credits = sb.maxCrd),
    "logphy_sideband_channel_reserved" -> logPhySidebandChannel(credits = 4),
    "logphy_sideband_channel_phy_turns" ->
      logPhySidebandChannel(credits = sb.maxCrd),
    "sideband_switch_phy" ->
      partOf(logPhySidebandChannel(credits = 4), "SidebandSwitch"),
    "sideband_switch_adapter" ->
      partOf(d2dAdapter(separate = false), "SidebandSwitch"),
    "sideband_switch_protocol" ->
      partOf(protocolLayer(separate = false), "SidebandSwitch"),
    "skid_buffer" -> skidBuffer,
    "adapter_timers" -> adapterTimers,

    // Only for the counters of the Adapter
    "timer_limits" -> d2dAdapter(separate = false),
    "mainband_resets" -> mainbandResets,
    "d2c_engines" -> d2cEngines,
    "phy_signal_translation" -> phySignalTranslation,
    "ucie_rx_queue" -> ucieRxQueue,
    "logical_phy" -> logicalPhy,
    "rdi_reset_values" -> logicalPhy,
    "protocol_layer" -> protocolLayer(separate = false),
    "protocol_layer_sep" -> protocolLayer(separate = true),
    "adapter_rx_gate" -> mainbandRxGate(inAdapter = true),
    "d2d_adapter" -> d2dAdapter(separate = false),
    "d2d_adapter_sep" -> d2dAdapter(separate = true),
    "d2d_adapter_regs" ->
      d2dAdapterRegs(settings.flits).copy(defines = flitDefines),
    "phy_timer_regs" -> phyTimerRegs(chip.regs),
    "phy_timer_regs_chip" -> phyTimerRegs(UcieTLParams().settings.regParams),
    "register_resets" -> registerResets,

    // Same controller, but with every layer in place
    "controller_reset" -> registerResets,
    "link_termination" -> linkTermination,
    "flit_256b_crc" -> flit256BCrc,
    "flit_68b_crc" -> flit68BCrc,
    "flit_tx" -> flitPath("FlitTxView")(new wrappers.FlitTxView(_, _)),
    "flit_68b_tx" -> flit68Path("Flit68TxView")(new wrappers.Flit68TxView(_)),
    "flit_68b_rx" -> flit68Path("Flit68RxView")(new wrappers.Flit68RxView(_)),

    // Receive gate resets the path again and again, and the sequence
    // numbers have to survive it
    "flit_rx" -> flitPath("FlitRxView")(new wrappers.FlitRxView(_, _)),
    "retry_tx" -> retryTx(on68B = false),
    "retry_tx_68b" -> retryTx(on68B = true),
    "retry_control" -> retryControl,
    "flit_record_queue" -> flitRecordQueue,
    "adapter_mainband" -> adapterMainband(separate = false),
    "adapter_mainband_sep" -> adapterMainband(separate = true),
    "adapter_mainband_68b" -> adapterMainband(separate = false),
    "adapter_mainband_sep_68b" -> adapterMainband(separate = true),
    "adapter_exchange" -> adapterExchange,
    "adapter_flit_gates" -> adapterFlitGates(separate = false),
    "adapter_flit_gates_sep" -> adapterFlitGates(separate = true),
    "adapter_flit_regs" -> d2dAdapterRegs(settings.flits)
  )

  // Reason why a target has nothing to check in this build
  def skipped(name: String): Option[String] = {
    val flits = settings.flits
    val on256B = Set("flit_256b_crc", "flit_tx", "flit_rx", "retry_tx")
    val on68B = Set(
      "flit_68b_crc",
      "flit_68b_tx",
      "flit_68b_rx",
      "retry_tx_68b",
      "adapter_mainband_68b",
      "adapter_mainband_sep_68b"
    )
    val without68B = Set("adapter_mainband", "adapter_mainband_sep")
    val onAny = Set(
      "error_crossing",
      "crc_injection",
      "crc_injection_sep",
      "link_parity",
      "parity_negotiation",
      "retry_control",
      "flit_record_queue",
      "adapter_exchange",
      "adapter_flit_gates",
      "adapter_flit_gates_sep",
      "adapter_flit_regs"
    )
    if (!flits.built && (on256B ++ on68B ++ without68B ++ onAny)(name))
      Some("this build has Raw Format alone, set formats=all")
    else if (!flits.has256B && on256B(name))
      Some("this build has none of Formats 3 to 6")
    else if (!flits.has68B && on68B(name))
      Some("this build has no Format 2")
    else if (flits.has68B && without68B(name))
      Some(s"with Format 2 built ${name}_68b has all of it")
    else None
  }

  private def flitFormats = Seq(
    "FORMATS" -> settings.flits.formats.map(1 << _).sum
  )

  // 68B format has its own blocks
  private def flitPath(top: String)(gen: (Int, Set[Int]) => RawModule) = {
    val formats = settings.flits.formats - FlitFormatNumber.Flit68B
    Target(
      gen = () => gen(fdi.nBytes, formats),
      top = top,
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_BYTES" -> fdi.nBytes,
        "FORMATS" -> formats.map(1 << _).sum
      )
    )
  }

  // 68B format has only transfers of 64B
  private def flit68Path(top: String)(gen: Int => RawModule) = Target(
    gen = () => gen(64),
    top = top,
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq("N_BYTES" -> 64)
  )

  // `on68B` selects the flits of the 68B format in a build with all formats
  private def retryTx(on68B: Boolean) = {
    val flits = settings.flits
    val rows = flits.retryBufferRows
    val perFlit = rows * fdi.nBytes / 256
    Target(
      gen = () => new wrappers.RetryTxView(fdi.nBytes, flits, on68B),
      top = "RetryTxView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_BYTES" -> fdi.nBytes,
        "IS_68B" -> (if (on68B) 1 else 0),
        "BUFFER_ROWS" -> rows,
        "BUFFER_FLITS" -> (if (on68B) rows else perFlit),
        "SLOT_W" -> log2Ceil(if (flits.has68B) rows else perFlit),
        "FORMATS" -> (if (on68B) 1 << FlitFormatNumber.Flit68B
                      else
                        (flits.formats - FlitFormatNumber.Flit68B)
                          .map(1 << _)
                          .sum)
      )
    )
  }

  private def retryControl = Target(
    gen =
      () => new wrappers.RetryControlView(fdi.nBytes, afe.mbSerializerRatio),
    top = "RetryControlView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq("N_BYTES" -> fdi.nBytes, "RATIO" -> afe.mbSerializerRatio)
  )

  private def flitRecordQueue = Target(
    gen = () => new wrappers.FlitRecordQueueView,
    top = "FlitRecordQueueView",
    clocks = Seq("clk", "rx_clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def adapterMainband(separate: Boolean) = Target(
    gen = () =>
      new wrappers.AdapterMainbandView(
        fdi.copy(flits = true),
        rdi,
        afe.mbSerializerRatio,
        settings.flits,
        separate
      ),
    top = "AdapterMainbandView",
    clocks = dividedClocks(separate),
    resets = Seq("rst"),
    params = Seq(
      "N_BYTES" -> fdi.nBytes,
      "SER_RATIO" -> afe.mbSerializerRatio,
      "SEPARATE" -> (if (separate) 1 else 0),
      "FORMATS" -> settings.flits.formats.map(1 << _).sum
    )
  )

  private def adapterExchange = Target(
    gen = () => new wrappers.AdapterExchangeView(sb, settings.flits),
    top = "AdapterExchangeView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = flitFormats
  )

  private def flit256BCrc = Target(
    gen = () => new wrappers.Flit256BCrcView(fdi.nBytes),
    top = "Flit256BCrcView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq("N_BYTES" -> fdi.nBytes)
  )

  private def flit68BCrc = Target(
    gen = () => new wrappers.Flit68BCrcView(fdi.nBytes),
    top = "Flit68BCrcView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq("N_BYTES" -> fdi.nBytes)
  )

  // Lane map code is an input, so this covers x16, x8 and x4
  private def mainbandTxController = {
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

  // With one clock the framing history is cleared synchronously, with divided
  // clocks asynchronously, so each has a target
  private def mainbandRxController(asyncHistoryClear: Boolean) = {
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

  // `separate` is the chip's build with divided clocks
  private def mainbandTxDomain(separate: Boolean) = {
    Target(
      gen = () =>
        new wrappers.MainbandTxDomainView(
          afe,
          rdi,
          separate,
          resetValues.txWordsInPhy
        ),
      top = "MainbandTxDomainView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "TX_WORDS_IN_PHY" -> resetValues.txWordsInPhy,
        "N_BYTES" -> rdi.nBytes,
        "POSTAMBLE_WORDS_W" -> MainbandClockWaveform.postambleWordsWidth
      )
    )
  }

  // `separate` is the chip's build with divided clocks
  private def mainbandRxDomain(separate: Boolean) = {
    Target(
      gen = () =>
        new wrappers.MainbandRxDomainView(
          afe,
          rdi,
          separate,
          resetValues.rxWordsInPhy
        ),
      top = "MainbandRxDomainView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "RX_WORDS_IN_PHY" -> resetValues.rxWordsInPhy,
        "N_BYTES" -> rdi.nBytes,
        "SEPARATE" -> (if (separate) 1 else 0)
      )
    )
  }

  private def mainbandClockWaveform = {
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

  // Host uses the ratio only for the park timeout. A short one keeps a
  // parked clock within proof depth, and serRatio 32 has the longest one, which
  // the spec's spacing has to cover.
  private def patternReaderCross(ratio: Int) = {
    val afe = settings.afeParams.copy(mbSerializerRatio = ratio)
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

  private def mainbandRxGate(inAdapter: Boolean) = {
    Target(
      gen = () => new wrappers.MainbandRxGateView(afe, inAdapter),
      top = "MainbandRxGateView",
      clocks = Seq("clk", "rx_clk"),
      resets = Seq("rst"),
      params = Seq("SER_RATIO" -> afe.mbSerializerRatio)
    )
  }

  private def patternWriterCross = {
    Target(
      gen = () => new wrappers.PatternWriterCrossView(afe),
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
    val groupUi = edu.berkeley.cs.uciedigital.logphy.ValidFraming.GroupUI
    Target(
      // Receive path gives it an asynchronous reset
      gen = () =>
        new MainbandRxDescrambler(afe) with RequireAsyncReset {
          override def desiredName = "MainbandRxDescrambler"
        },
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
    params = Seq("SER_RATIO" -> afe.mbSerializerRatio)
  )

  private def errorCrossing = Target(
    gen = () => new wrappers.ErrorCrossingView,
    top = "ErrorCrossingView",
    clocks = Seq("clk", "rx_clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def crcInjection(separate: Boolean) = Target(
    gen = () => new wrappers.CrcInjectionView(separate),
    top = "CrcInjectionView",
    clocks = if (separate) Seq("clk", "tx_clk") else Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def linkParity = Target(
    gen = () => new wrappers.LinkParityView(rdi),
    top = "LinkParityView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq("N_BYTES" -> rdi.nBytes)
  )

  private def parityNegotiation = Target(
    gen = () => new wrappers.ParityNegotiationView(sb, rdi),
    top = "ParityNegotiationView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq("N_BYTES" -> rdi.nBytes)
  )

  // With 5 cycles for a millisecond, whole on and off periods are within proof
  // depth. It is no power of two, so the wrap is checked too. The chip's value
  // is proven from a start close to its end.
  private def sbInit(oneMs: Int) = {
    Target(
      gen = () => new wrappers.SBInitView(sb, oneMs),
      top = "SBInitView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("ONE_MS" -> oneMs)
    )
  }

  private def trainError = Target(
    gen = () => new wrappers.TrainErrorView(sb),
    top = "TrainErrorView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def phyRetrainHandshake = Target(
    gen = () => new wrappers.PhyRetrainView(sb),
    top = "PhyRetrainView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def mbTrain = Target(
    gen = () => new wrappers.MBTrainView(settings),
    top = "MBTrainView",
    clocks = Seq("clk"),
    resets = Seq("por"),
    params = Seq()
  )

  private def ucieRxQueue = {
    Target(
      gen = () => new wrappers.UcieRxQueueView,
      top = "UcieRxQueueView",
      clocks = Seq("clk", "rx_clk", "chip_clk"),
      resets = Seq("chip_rst"),
      params = Seq(
        "WORD_BITS" -> wrappers.UcieRxQueueView.WordBits,
        "DEPTH" -> wrappers.UcieRxQueueView.depth
      )
    )
  }

  // Widths of the tile controls come from the PHY. What isn't gated is one
  // word per Lane.
  private def phySignalTranslation = {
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
    gen = () => new wrappers.D2CStartView(settings),
    top = "D2CStartView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def d2cEngines = Target(
    gen = () => new wrappers.D2CEnginesView(settings),
    top = "D2CEnginesView",
    clocks = Seq("clk"),
    resets = Seq("por"),
    params = Seq("SER_RATIO" -> afe.mbSerializerRatio)
  )

  private def runtimeRecal = Target(
    gen = () => new wrappers.RuntimeRecalView(sb),
    top = "RuntimeRecalView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  private def runtimeRecalRequester = Target(
    gen = () => new wrappers.RuntimeRecalRequesterView(sb),
    top = "RuntimeRecalRequesterView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  // With 24 cycles for the state timeout, SBINIT's 1 ms is 3 cycles, as in
  // sb_init. Three retries are enough to use them all up, and the chip's number
  // has its own target.
  private def linkTrainingSm(retryW: Int) = {
    val timeout = 24
    val sb = settings.sidebandParams.copy(
      trainingTimeoutCycles = timeout,
      sbInitPhaseCycles = timeout / 8
    )
    Target(
      gen = () => new wrappers.LinkTrainingSMView(sb, afe, retryW),
      top = "LinkTrainingSMView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("STATE_TIMEOUT" -> sb.trainingTimeoutCycles)
    )
  }

  private def trainer = {
    Target(
      gen = () => new wrappers.TrainerView(afe),
      top = "TrainerView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("MB_LANES" -> afe.mbLanes)
    )
  }

  private def mainbandRxAligner = {
    Target(
      gen = () => new wrappers.MainbandRxAlignerView(afe),
      top = "MainbandRxAlignerView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio,
        "N_BYTES" -> rdi.nBytes
      )
    )
  }

  // One target for all of MBINIT, as both halves share the sub-state, leave
  // each one together and meet in the resolution of PARAM
  private def mbInit = {
    Target(
      gen = () => new wrappers.MBInitView(afe, sb),
      top = "MBInitView",
      clocks = Seq("clk"),
      resets = Seq("por"),
      params = Seq("N_LANES" -> afe.mbLanes)
    )
  }

  // Half with the results, which MBINIT and MBTRAIN share
  private def txD2CResponder = {
    Target(
      gen = () => new wrappers.TxD2CResponderView(afe, sb),
      top = "TxD2CResponderView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio
      )
    )
  }

  // Timeout is an input, as software sets it
  private def rdiFdiHandshakes = Target(
    gen = () => new wrappers.RdiFdiHandshakesView,
    top = "RdiFdiHandshakesView",
    clocks = Seq("clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  // Chip's controller, with the settings of this build
  private def chip = settings.topParams

  // Chip selects the reset of the registers, so this is the chip's
  // controller
  private def registerResets = {
    val chip = UcieTLParams(includeDefaultModels = false)
    val top = chip.settings.withLanes(chip.numLanes).topParams

    // Registers hang on the controller's own bus node, as in the chip
    val regs =
      top.regs.copy(includeRegNode = false, includeInterruptNode = false)
    Target(
      gen = () =>
        LazyModule(
          new wrappers.ChipControllerView(chip, top.copy(regs = regs))(
            Parameters.empty
          )
        ).module,
      top = "ChipControllerView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "CONTROLS_BASE" -> UcieController.ctrlBase,
        "CONTROLLER_RST" -> (UcieController.ctrlBase + 24)
      )
    )
  }

  // Some registers reset to what the build says about its PHY
  private def phyTimerRegs(regs: UcieRegParams) = {
    val part = regs.phyCapability
    val termAtRate = UcieRegParams.rxTermAtRateBits(part).toInt
    Target(
      gen = () => new wrappers.PhyTimerRegsView(regs),
      top = "PhyTimerRegsView",
      clocks = Seq("clk"),
      resets = Seq("por"),
      params = Seq(
        "RX_TERM_START" -> termAtRate,
        "REMOTE_RX_TERM_START" -> termAtRate,
        "PART_TERMINATED_START" -> (if (part.terminatedLink) 1 else 0),
        "PART_RX_CLOCK_MODE_START" -> part.rxClockModeSupport,
        "VENDOR_ID_START" -> regs.vendorId,
        "TX_WORDS_START" -> regs.txWordsInPhy,
        "RX_WORDS_START" -> regs.rxWordsInPhy
      )
    )
  }

  // Some rates are terminated in an uneven pattern, so reading the table in the
  // wrong order or at the wrong rate shows
  private def linkTermination = {
    val regs = chip.regs.copy(phyCapability =
      chip.regs.phyCapability.copy(
        terminatedAtRate = Map(12 -> true, 48 -> true, 64 -> true)
      )
    )
    Target(
      gen = () =>
        new wrappers.LinkTerminationView(
          regs,
          chip.logPhy.afe,
          chip.logPhy.retryW
        ),
      top = "LinkTerminationView",
      clocks = Seq("clk"),
      resets = Seq("por"),
      params = Seq()
    )
  }

  private def rdiController = Target(
    gen = () => new wrappers.RdiControllerView(sb),
    top = "RdiControllerView",
    clocks = Seq("clk"),
    resets = Seq("por"),
    params = Seq(
      "PM_NAK_FLOOR" -> sb.pmNakFloorCycles,
      "PM_DEADLINE" -> UcieTiming.pmResponseDeadlineCycles,
      "PM_RETRY_FLOOR" -> sb.pmRetryFloorCycles
    )
  )

  // Cycles for which the remote stays in RESET, the least that the receiver
  // accepts, so that a proof reaches the end
  private final val remoteReset = 1024

  private def sidebandLinkDeserializer = {
    Target(
      gen = () => new wrappers.SidebandLinkDeserializerView(remoteReset),
      top = "SidebandLinkDeserializerView",
      clocks = Seq("clk", "rx_clk"),
      resets = Seq("rst"),
      params = Seq("REMOTE_RESET" -> remoteReset)
    )
  }

  private def skidBuffer = {
    Target(
      gen = () => new wrappers.SkidBufferView(sb.sbNodeMsgWidth),
      top = "SkidBufferView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("DATA_W" -> sb.sbNodeMsgWidth)
    )
  }

  private def sidebandLinkSerializer = {
    Target(
      gen = () => new wrappers.SidebandLinkSerializerView(sb),
      top = "SidebandLinkSerializerView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("MSG_W" -> sb.sbNodeMsgWidth)
    )
  }

  private def sidebandMessageExchanger = {
    Target(
      gen = () => new wrappers.SidebandMessageExchangerView(sb),
      top = "SidebandMessageExchangerView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("MSG_W" -> sb.sbNodeMsgWidth)
    )
  }

  // With few credits the queues are short enough for a proof to fill them. The
  // chip's number is for rules that depend on it. The completion queue always
  // has the least depth that the link node accepts.
  private def logPhySidebandChannel(credits: Int) = {
    val nc = 32
    val depths = settings.queueDepths.copy(
      messageRequestOrResponse = credits,
      regAccessRequest = credits,
      other = credits
    )
    Target(
      gen = () =>
        new wrappers.LogPhySidebandChannelView(
          sb,
          nc,
          credits,
          remoteReset,
          depths
        ),
      top = "LogPhySidebandChannelView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "MSG_W" -> sb.sbNodeMsgWidth,
        "NC_W" -> nc,
        "CREDITS" -> credits,
        "REMOTE_RESET" -> remoteReset,
        "CPL_DEPTH" -> depths.regAccessCompletion
      )
    )
  }

  // Module as its layer builds it, with unused ports tied. Its clock and
  // reset keep their own names.
  private def partOf(layer: Target, top: String) = layer.copy(
    top = top,
    clocks = Seq("clock"),
    resets = Seq("reset"),
    params = Seq()
  )

  // Four credits, so that a proof can fill the queues. The completion queue
  // keeps the 32 entries that it needs to always accept a completion.
  private def sidebandInterfaceNode = {
    val nc = 32
    val credits = 4
    Target(
      gen = () =>
        new wrappers.SidebandInterfaceNodeView(
          nc,
          credits,
          settings.queueDepths.copy(
            messageRequestOrResponse = credits,
            regAccessRequest = credits,
            other = credits
          )
        ),
      top = "SidebandInterfaceNodeView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("NC" -> nc, "CREDITS" -> credits)
    )
  }

  // Divided clocks have no fixed ratio to the control clock, so all three
  // run free
  private def mainbandResets = Target(
    gen = () => new wrappers.MainbandResetsView,
    top = "MainbandResetsView",
    clocks = Seq("clk", "tx_clk", "rx_clk"),
    resets = Seq("rst"),
    params = Seq()
  )

  // Blocks that LogicalPhy connects are left out
  private def logicalPhy = {
    Target(
      gen = () =>
        new wrappers.LogicalPhyView(
          afe,
          rdi,
          sb,
          LogicalPhyTopParams.retryW,
          settings.queueDepths
        ),
      top = "LogicalPhyView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq(
        "N_BYTES" -> rdi.nBytes,
        "NC" -> rdi.ncWidth,
        "N_LANES" -> afe.mbLanes,
        "SER_RATIO" -> afe.mbSerializerRatio
      )
    )
  }

  private def flitDefines =
    if (settings.flits.built) Seq("HAS_FLIT_FORMATS") else Nil

  // One clock, as the spec has for FDI and RDI, or the chip's three
  private def dividedClocks(separate: Boolean) =
    if (separate) Seq("clk", "tx_clk", "rx_clk") else Seq("clk")

  private def protocolLayer(separate: Boolean) = {
    val withFlits =
      if (settings.flits.built) fdi.copy(flits = true) else fdi
    Target(
      gen = () =>
        new wrappers.ProtocolLayerView(
          withFlits,
          sb,
          settings.queueDepths,
          separate
        ),
      top = "ProtocolLayerView",
      clocks = dividedClocks(separate),
      resets = Seq("rst"),
      params = Seq(
        "N_BYTES" -> fdi.nBytes,
        "NC" -> fdi.ncWidth,
        "CREDITS" -> sb.maxCrd,
        "SEPARATE" -> (if (separate) 1 else 0)
      ),
      defines = flitDefines
    )
  }

  // Shorter times, so that a proof reaches their ends, in the same order as on
  // the chip. A millisecond is 16 cycles.
  private final val adapterMs = 16

  // Value of the register for the Adapter's timeout
  private final val adapterTimeout = 8 * adapterMs
  private def adapterSideband =
    settings.sidebandParams.copy(
      linkErrorMinResidencyCycles = 16 * adapterMs,
      pmNakFloorCycles = 16,
      pmRetryFloorCycles = 32
    )

  private def adapterParams(
      fdi: FdiParams,
      sb: SidebandParams,
      separate: Boolean
  ) = Seq(
    "N_BYTES" -> fdi.nBytes,
    "NC" -> fdi.ncWidth,
    "N_LANES" -> afe.mbLanes,
    "SER_RATIO" -> afe.mbSerializerRatio,
    "RX_QUIET_CLOCKS" -> UcieTiming.parkedAfterCycles(afe.mbSerializerRatio),
    "CREDITS" -> sb.maxCrd,
    "ADAPTER_TIMEOUT" -> adapterTimeout,
    "LINK_ERROR_MIN" -> sb.linkErrorMinResidencyCycles,
    "PM_NAK_FLOOR" -> sb.pmNakFloorCycles,
    "PM_DEADLINE" -> 32,
    "PM_RETRY_FLOOR" -> sb.pmRetryFloorCycles,
    "PIN_DELAY" -> D2DSidebandModuleIO.pinDelay,
    "SEPARATE" -> (if (separate) 1 else 0)
  )

  // Same times as long as on the chip
  private def adapterTimers = {
    Target(
      gen = () => new wrappers.AdapterTimersView(sb),
      top = "AdapterTimersView",
      clocks = Seq("clk"),
      resets = Seq("rst"),
      params = Seq("CLOCKS_PER_US" -> UcieTiming.cyclesFor(0.000001))
    )
  }

  private def d2dAdapter(separate: Boolean) = {
    val sb = adapterSideband
    Target(
      gen = () =>
        new wrappers.D2DAdapterView(
          fdi,
          rdi,
          sb,
          settings.queueDepths,
          afe.mbSerializerRatio,
          separate,
          settings.flits
        ),
      top = "D2DAdapterView",
      clocks = dividedClocks(separate),
      resets = Seq("rst"),
      params = adapterParams(fdi, sb, separate),
      defines = flitDefines
    )
  }

  // Whole Adapter with flit formats
  private def adapterFlitGates(separate: Boolean) = {
    val sb = adapterSideband
    val withFlits = fdi.copy(flits = true)
    Target(
      gen = () =>
        new wrappers.D2DAdapterView(
          withFlits,
          rdi,
          sb,
          settings.queueDepths,
          afe.mbSerializerRatio,
          separate,
          settings.flits
        ),
      top = "D2DAdapterView",
      clocks = dividedClocks(separate),
      resets = Seq("rst"),
      params = adapterParams(withFlits, sb, separate) ++ flitFormats
    )
  }

  // Register map and the clocks of the chip
  private def d2dAdapterRegs(flits: FlitParams) = {
    val chip = this.chip.withFlits(flits)
    val top = chip.copy(regs =
      chip.regs.copy(
        includeInterruptNode = false,
        adapterTimeoutCycles = adapterTimeout
      )
    )
    val sb = adapterSideband
    val regMap = top.regs.allocation
    val mailboxBase =
      regMap.dvsecBase + DvsecOffsets.mailboxBase(regMap.numLocators)

    // PHY Capability of this build, by the bit positions of the spec
    val pc = top.regs.phyCapability
    val isStandard = top.regs.packageType == UciePackageType.Standard
    val phyCapability = Seq(
      pc.terminatedLink -> 3,
      pc.txEqSupport -> 4,
      isStandard -> 15,
      pc.tcmSupport -> 16,
      pc.tarrSupport -> 17
    ).collect { case (true, bit) => 1 << bit }.sum +
      (pc.txVswingCode << 5) + (pc.rxClockModeSupport << 11) +
      (pc.rxClockPhaseSupport << 13)

    // Link Capability in the same way, without options. Bit 11 is Format 2.
    val formats = flits.formats.map(1 << _).sum
    val linkWidth = top.regs.maxLinkWidth
    val linkCapability = Seq(
      top.regs.rawFormatCapable -> 0,
      !isStandard -> 10,
      flits.built -> 19,
      (!isStandard && linkWidth == 32) -> 20,
      (isStandard && linkWidth == 8) -> 22
    ).collect { case (true, bit) => 1 << bit }.sum +
      (UcieRegParams.widthEncoding(linkWidth) << 1) +
      (UcieRegParams.speedEncoding(top.regs.maxLinkSpeedGTs) << 4) +
      (formats << 9)
    Target(
      gen = () =>
        LazyModule(
          new wrappers.D2DAdapterRegsView(top, sb, separateClocks = true)(
            Parameters.empty
          )
        ).module,
      top = "D2DAdapterRegsView",
      clocks = dividedClocks(true),
      resets = Seq("rst"),
      params = adapterParams(top.adapter.fdi, sb, separate = true) ++ Seq(
        "LINK_TEST_BASE" ->
          (regMap.d2dPhyBase + PhyOffsets.RuntimeLinkTestControl).toInt,
        "LINK_CAPABILITY" -> linkCapability,
        "LINK_CAPABILITY_BASE" ->
          (regMap.dvsecBase + DvsecOffsets.LinkCapability).toInt,
        "HIGHEST_SPEED" ->
          UcieRegParams.speedEncoding(UcieRegParams.HighestSpeedGTs),
        "PHY_CAPABILITY" -> phyCapability,
        "PHY_CAPABILITY_BASE" ->
          (regMap.d2dPhyBase + PhyOffsets.PhyCapability).toInt,
        "PART_CAPABILITY_BASE" ->
          (regMap.phyVendorBase.get + PhyVendorOffsets.PartCapability).toInt,
        "VENDOR_ID_BASE" ->
          (regMap.phyVendorBase.get + PhyVendorOffsets.VendorId).toInt,
        "VENDOR_ID" -> top.regs.vendorId,
        "D2D_PHY_BASE" -> regMap.d2dPhyBase.toInt,
        "PHY_VENDOR_BASE" -> regMap.phyVendorBase.get.toInt,
        "ADAPTER_VENDOR_BASE" -> regMap.d2dVendorBase.get.toInt,
        "MAILBOX_BASE" -> mailboxBase.toInt,
        "MAILBOX_IS_LAST" ->
          (if (top.regs.deviceType == UcieDeviceType.RP) 0 else 1)
      ) ++ (if (flits.built) Seq("FORMATS" -> formats) else Nil)
    )
  }
}
