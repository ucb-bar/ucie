package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{FdiParams, RdiParams, UcieTiming}
import edu.berkeley.cs.uciedigital.d2dadapter._

/** Format as pins, one bit for each format number. No bit set is Raw Format.
  */
object FormatPins {
  val width = 7
  def connect(levels: FlitFormatLevels, pins: UInt): Unit = {
    levels.endHeader := pins(FlitFormatNumber.Std256BEndHeader)
    levels.startHeader := pins(FlitFormatNumber.Std256BStartHeader)
    levels.latOpt := pins(FlitFormatNumber.LatOpt256B)
    levels.latOptOptional := pins(FlitFormatNumber.LatOpt256BOptionalBytes)
    levels.flit68.foreach(_ := pins(FlitFormatNumber.Flit68B))
  }
  def from(levels: FlitFormatLevels): UInt = {
    val pins = WireDefault(VecInit(Seq.fill(width)(false.B)))
    pins(FlitFormatNumber.Std256BEndHeader) := levels.endHeader
    pins(FlitFormatNumber.Std256BStartHeader) := levels.startHeader
    pins(FlitFormatNumber.LatOpt256B) := levels.latOpt
    pins(FlitFormatNumber.LatOpt256BOptionalBytes) := levels.latOptOptional
    levels.flit68.foreach(pins(FlitFormatNumber.Flit68B) := _)
    pins.asUInt
  }
}

/** Flit's kind as {nop, replay, payload}. */
object FlitKindPins {
  def connect(kind: FlitKind, pins: UInt): Unit = {
    kind.payload := pins(0)
    kind.replay := pins(1)
    kind.nop := pins(2)
  }
  def from(kind: FlitKind): UInt =
    VecInit(kind.payload, kind.replay, kind.nop).asUInt
}

/** Adapter's transmit path for the 256B formats, with every pin free. */
class FlitTxView(nBytes: Int, formats: Set[Int]) extends RawModule {
  override def desiredName = "FlitTxView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val format = IO(Input(UInt(FormatPins.width.W)))
  val open = IO(Input(Bool()))
  val sink = IO(Input(Bool()))
  val busy = IO(Output(Bool()))
  val fdi_irdy = IO(Input(Bool()))
  val fdi_valid = IO(Input(Bool()))
  val fdi_data = IO(Input(UInt((8 * nBytes).W)))
  val fdi_trdy = IO(Output(Bool()))
  val rdi_irdy = IO(Output(Bool()))
  val rdi_valid = IO(Output(Bool()))
  val rdi_data = IO(Output(UInt((8 * nBytes).W)))
  val rdi_trdy = IO(Input(Bool()))

  // Interface to Retry
  private val beats = Flit256B.bytes / nBytes
  val retry_on = IO(Input(Bool()))
  val retry_run = IO(Input(Bool()))
  val retry_may = IO(Input(UInt(3.W)))
  val payload_command = IO(Input(UInt(2.W)))
  val payload_number = IO(Input(UInt(8.W)))
  val replay_command = IO(Input(UInt(2.W)))
  val replay_number = IO(Input(UInt(8.W)))
  val nop_command = IO(Input(UInt(2.W)))
  val nop_number = IO(Input(UInt(8.W)))
  val row = IO(Input(UInt((8 * nBytes).W)))
  val row_bad = IO(Input(Bool()))
  val starts = IO(Output(Bool()))
  val start_kind = IO(Output(UInt(3.W)))
  val under_way = IO(Output(Bool()))
  val beat_taken = IO(Output(Bool()))
  val beat_kind = IO(Output(UInt(3.W)))
  val beat_place = IO(Output(UInt(chisel3.util.log2Ceil(beats).max(1).W)))
  val beat_data = IO(Output(UInt((8 * nBytes).W)))

  // CRC bits that software wants inverted
  val flip = IO(Input(UInt(CrcInjection.mostBits.W)))
  val flip_free = IO(Output(Bool()))
  val flit_done = IO(Output(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new FlitTx(nBytes, formats))
    dut.io.injection.flip := flip
    flip_free := dut.io.injection.free
    flit_done := dut.io.injection.done
    dut.io.retryOn := retry_on
    FlitKindPins.connect(dut.io.retry.may, retry_may)
    dut.io.retry.forPayload.command := payload_command
    dut.io.retry.forPayload.number := payload_number
    dut.io.retry.forReplay.command := replay_command
    dut.io.retry.forReplay.number := replay_number
    dut.io.retry.forNop.command := nop_command
    dut.io.retry.forNop.number := nop_number
    dut.io.retry.row := row
    dut.io.retry.rowBad := row_bad
    starts := dut.io.retry.starts
    start_kind := FlitKindPins.from(dut.io.retry.startKind)
    under_way := dut.io.retry.underWay
    beat_taken := dut.io.retry.taken
    beat_kind := FlitKindPins.from(dut.io.retry.kind)
    beat_place := dut.io.retry.place
    beat_data := dut.io.retry.data
    FormatPins.connect(dut.io.format, format)
    dut.io.open := open
    dut.io.retry.run := retry_run
    dut.io.sink := sink
    busy := dut.io.busy
    dut.io.fdi.irdy := fdi_irdy
    dut.io.fdi.valid := fdi_valid
    dut.io.fdi.data := fdi_data
    fdi_trdy := dut.io.fdi.trdy
    rdi_irdy := dut.io.rdi.irdy
    rdi_valid := dut.io.rdi.valid
    rdi_data := dut.io.rdi.data
    dut.io.rdi.trdy := rdi_trdy
  }
}

/** Retry on the transmit side together with the path that builds the flits, on
  * one clock.
  */
class RetryTxView(nBytes: Int, flits: FlitParams, on68B: Boolean)
    extends RawModule {
  override def desiredName = "RetryTxView"

  private val beats = RetryTx.beats(nBytes, flits)
  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val format = IO(Input(UInt(FormatPins.width.W)))
  val sink = IO(Input(Bool()))
  val busy = IO(Output(Bool()))
  val fdi_irdy = IO(Input(Bool()))
  val fdi_valid = IO(Input(Bool()))
  val fdi_data = IO(Input(UInt((8 * nBytes).W)))
  val fdi_trdy = IO(Output(Bool()))
  val rdi_irdy = IO(Output(Bool()))
  val rdi_valid = IO(Output(Bool()))
  val rdi_trdy = IO(Input(Bool()))

  val fill_nops = IO(Input(UInt(RetryRegs.fillWidth.W)))
  val open = IO(Input(Bool()))
  val may_start = IO(Input(Bool()))
  val payload_open = IO(Input(Bool()))
  val epoch = IO(Input(Bool()))
  val settings = IO(Input(new RetrySettings))
  val record = IO(Input(chisel3.util.Valid(new FlitRecord)))
  val quiet = IO(Output(Bool()))
  val waits_for_ack = IO(Output(Bool()))
  val events = IO(Output(new RetryEvents))

  // Start of each flit, and its beats as they leave
  val starts = IO(Output(Bool()))
  val start_kind = IO(Output(UInt(3.W)))
  val start_command = IO(Output(UInt(2.W)))
  val start_number = IO(Output(UInt(RetryNumber.width.W)))
  val beat_taken = IO(Output(Bool()))
  val beat_kind = IO(Output(UInt(3.W)))
  val beat_place = IO(Output(UInt(chisel3.util.log2Ceil(beats).max(1).W)))
  val under_way = IO(Output(Bool()))
  val row = IO(Output(UInt((8 * nBytes).W)))

  // Only for the 68B format
  val no_place = IO(Output(Bool()))
  val in_stream = IO(Output(Bool()))
  val chunk_ends = IO(Output(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new RetryTx(nBytes, flits))
    dut.io.rowPerFlit.foreach(_ := on68B.B)
    no_place := false.B
    in_stream := false.B
    chunk_ends := false.B
    if (on68B) {
      val path = Module(new Flit68Tx(nBytes, beats))
      path.io.retry <> dut.io.flit
      path.io.injection.flip := 0.U
      path.io.on := format(FlitFormatNumber.Flit68B)
      path.io.retryOn := true.B
      path.io.open := open
      path.io.sink := sink
      path.io.fillNops := fill_nops
      busy := path.io.busy
      path.io.fdi.irdy := fdi_irdy
      path.io.fdi.valid := fdi_valid
      path.io.fdi.data := fdi_data
      fdi_trdy := path.io.fdi.trdy
      rdi_irdy := path.io.rdi.irdy
      rdi_valid := path.io.rdi.valid
      path.io.rdi.trdy := rdi_trdy
      no_place := Seq(path.beatFull, path.pausing, path.replayWaits)
        .map(BoringUtils.tapAndRead(_))
        .reduce(_ || _)
      in_stream := BoringUtils.tapAndRead(path.inStream)
      chunk_ends := path.io.retry.chunkEnds.get
    } else {
      val path =
        Module(new FlitTx(nBytes, flits.formats - FlitFormatNumber.Flit68B))
      if (flits.has68B) {
        val unused = Wire(new RetryFlitIO(nBytes, beats, has68B = true))
        unused := DontCare
        RetryFlitIO.share(dut.io.flit, path.io.retry, unused, false.B)
      } else path.io.retry <> dut.io.flit
      path.io.injection.flip := 0.U
      FormatPins.connect(path.io.format, format)
      path.io.retryOn := true.B
      path.io.open := open
      path.io.sink := sink
      busy := path.io.busy
      path.io.fdi.irdy := fdi_irdy
      path.io.fdi.valid := fdi_valid
      path.io.fdi.data := fdi_data
      fdi_trdy := path.io.fdi.trdy
      rdi_irdy := path.io.rdi.irdy
      rdi_valid := path.io.rdi.valid
      path.io.rdi.trdy := rdi_trdy
    }

    dut.io.control.on := true.B
    dut.io.control.open := open
    dut.io.control.mayStart := may_start
    dut.io.control.payloadOpen := payload_open
    dut.io.control.epoch := epoch
    dut.io.control.settings := settings
    dut.io.record := record
    quiet := dut.io.control.quiet
    waits_for_ack := dut.io.control.waitsForAck
    events := dut.io.control.events

    val flit = dut.io.flit
    val own = Mux(
      flit.startKind.replay,
      flit.forReplay,
      Mux(flit.startKind.nop, flit.forNop, flit.forPayload)
    )
    starts := flit.starts
    start_kind := FlitKindPins.from(flit.startKind)
    start_command := own.command
    start_number := own.number
    beat_taken := flit.taken
    beat_kind := FlitKindPins.from(flit.kind)
    beat_place := flit.place
    under_way := flit.underWay
    row := flit.row
  }
}

/** Adapter's receive path for the 256B formats, with every pin free. */
class FlitRxView(nBytes: Int, formats: Set[Int]) extends RawModule {
  override def desiredName = "FlitRxView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val format = IO(Input(UInt(FormatPins.width.W)))
  val open = IO(Input(Bool()))
  val over = IO(Input(Bool()))
  val busy = IO(Output(Bool()))
  val busy_next = IO(Output(Bool()))
  val rdi_valid = IO(Input(Bool()))
  val rdi_data = IO(Input(UInt((8 * nBytes).W)))
  val rdi_error = IO(Input(Bool()))
  val fdi_valid = IO(Output(Bool()))
  val fdi_data = IO(Output(UInt((8 * nBytes).W)))
  val fdi_error = IO(Output(Bool()))
  val flit_cancel = IO(Output(Bool()))
  val flit_end = IO(Output(Bool()))
  val flit_drop = IO(Output(Bool()))
  val flit_error = IO(Output(Bool()))

  // Sequence numbers have their own reset
  val retry_on = IO(Input(Bool()))
  val number_rst = IO(Input(Bool()))
  val epoch = IO(Input(Bool()))
  val record = IO(Output(chisel3.util.Valid(new FlitRecord)))
  val crc_error = IO(Output(Bool()))
  val lost_place = IO(Output(Bool()))
  val bad_number = IO(Output(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new FlitRx(nBytes, formats))
    dut.io.retry.on := retry_on
    dut.io.retry.reset := number_rst.asAsyncReset
    dut.io.retry.epoch := epoch
    record := dut.io.retry.record
    crc_error := dut.io.retry.crcError
    lost_place := dut.io.retry.lostPlace
    bad_number := dut.io.retry.badNumber
    dut.io.verdictReset := rst.asAsyncReset
    FormatPins.connect(dut.io.format, format)
    dut.io.open := open
    dut.io.over := over
    busy := dut.io.busy
    busy_next := dut.io.busyNext
    dut.io.rdi.valid := rdi_valid
    dut.io.rdi.data := rdi_data
    dut.io.rdi.error := rdi_error
    fdi_valid := dut.io.fdi.valid
    fdi_data := dut.io.fdi.data
    fdi_error := dut.io.fdi.error
    flit_cancel := dut.io.verdict.cancel
    flit_end := dut.io.verdict.end
    flit_drop := dut.io.verdict.drop
    flit_error := dut.io.flitError
  }
}

/** Adapter's whole mainband path with flit formats, including its gates and
  * clock crossings.
  */
class AdapterMainbandView(
    fdiParams: FdiParams,
    rdiParams: RdiParams,
    ratio: Int,
    flits: FlitParams,
    val separate: Boolean
) extends RawModule
    with DividedClocks {
  override def desiredName = "AdapterMainbandView"

  // Adapter's flops drive the control pins, so they change only on clk
  private def onClk[T <: Data](pin: T): T =
    withClockAndReset(clk, dom_rst.asAsyncReset)(
      RegNext(pin, 0.U.asTypeOf(chiselTypeOf(pin)))
    )

  val format_in = IO(Input(UInt(FormatPins.width.W)))
  val tx_gate_in = IO(Input(Bool()))
  val tx_sink_in = IO(Input(Bool()))
  val rx_wanted_in = IO(Input(Bool()))
  val format = IO(Output(UInt(FormatPins.width.W)))
  val tx_gate = IO(Output(Bool()))
  val tx_sink = IO(Output(Bool()))
  val rx_wanted = IO(Output(Bool()))
  val ready = IO(Output(Bool()))
  val tx_shut = IO(Output(Bool()))
  val rx_shut = IO(Output(Bool()))
  val flit_error = IO(Output(Bool()))

  val retry_on_in = IO(Input(Bool()))
  val clear_in = IO(Input(Bool()))
  val payload_open_in = IO(Input(Bool()))
  val may_start_in = IO(Input(Bool()))
  val settings_in = IO(Input(new RetrySettings(flits.has68B)))
  val retry_on = IO(Output(Bool()))
  val clear = IO(Output(Bool()))
  val payload_open = IO(Output(Bool()))
  val may_start = IO(Output(Bool()))
  val settings = IO(Output(new RetrySettings(flits.has68B)))
  val quiet = IO(Output(Bool()))
  val waits_for_ack = IO(Output(Bool()))
  val events = IO(Output(new RetryEvents))
  val crc_error = IO(Output(Bool()))
  val lost_place = IO(Output(Bool()))
  val bad_number = IO(Output(Bool()))
  val inject_in = IO(Input(new CrcInjectionRegs))
  val inject = IO(Output(new CrcInjectionRegs))
  val inject_busy = IO(Output(Bool()))

  // Whether RDI is Active, and whether the Link has ended
  val rdi_active_in = IO(Input(Bool()))
  val may_cut_in = IO(Input(Bool()))
  val timeout_in = IO(Input(UInt(UcieTiming.timerWidth.W)))
  val rdi_active = IO(Output(Bool()))
  val may_cut = IO(Output(Bool()))
  val timeout = IO(Output(UInt(UcieTiming.timerWidth.W)))
  val lost_word = IO(Output(Bool()))
  val is_raw_in = IO(Input(Bool()))
  val is_raw = IO(Output(Bool()))
  val parity_tx_in = IO(Input(Bool()))
  val parity_rx_in = IO(Input(Bool()))
  val parity_inserts_in = IO(Input(UInt(3.W)))
  val parity_tx = IO(Output(Bool()))
  val parity_rx = IO(Output(Bool()))
  val parity_inserts = IO(Output(UInt(3.W)))
  val parity_follows = IO(Output(Bool()))
  val parity_errors = IO(Output(UInt(LinkParity.logBytes.W)))

  val fdi_irdy = IO(Input(Bool()))
  val fdi_valid = IO(Input(Bool()))
  val fdi_data = IO(Input(UInt((8 * fdiParams.nBytes).W)))
  val fdi_trdy = IO(Output(Bool()))
  val rdi_irdy = IO(Output(Bool()))
  val rdi_valid = IO(Output(Bool()))
  val rdi_data = IO(Output(UInt((8 * rdiParams.nBytes).W)))
  val rdi_trdy = IO(Input(Bool()))

  val rdi_rx_valid = IO(Input(Bool()))
  val rdi_rx_data = IO(Input(UInt((8 * rdiParams.nBytes).W)))
  val rdi_rx_error = IO(Input(Bool()))
  val fdi_rx_valid = IO(Output(Bool()))
  val fdi_rx_data = IO(Output(UInt((8 * fdiParams.nBytes).W)))
  val fdi_rx_error = IO(Output(Bool()))
  val flit_cancel = IO(Output(Bool()))
  val flit_end = IO(Output(Bool()))
  val flit_drop = IO(Output(Bool()))

  format := onClk(format_in)
  tx_gate := onClk(tx_gate_in)
  tx_sink := onClk(tx_sink_in)
  rx_wanted := onClk(rx_wanted_in)

  val dut = onChipReset {
    Module(new D2DMainbandModule(fdiParams, rdiParams, separate, ratio, flits))
  }
  dut.io.clkRst := clkRst
  dut.io.state.txGate := tx_gate
  dut.io.state.txSink := tx_sink
  dut.io.state.rxWanted := rx_wanted

  // Only Raw Format asks after a stall, which has its own targets
  dut.io.state.txAsk := false.B
  dut.io.rdi.plStallReq := false.B
  private val flit = dut.io.state.flit.get
  rdi_active := onClk(rdi_active_in)
  may_cut := onClk(may_cut_in)
  timeout := onClk(timeout_in)
  dut.io.state.rdiActive := rdi_active
  flit.mayCut := may_cut
  flit.timeoutCycles := timeout
  lost_word := flit.retry.lostWord
  FormatPins.connect(flit.format, format)
  ready := flit.ready
  flit_error := flit.error
  retry_on := onClk(retry_on_in)
  clear := onClk(clear_in)
  payload_open := onClk(payload_open_in)
  may_start := onClk(may_start_in)
  settings := onClk(settings_in)
  flit.retry.on := retry_on
  flit.retry.clear := clear
  flit.retry.payloadOpen := payload_open
  flit.retry.mayStart := may_start
  flit.retry.settings := settings
  quiet := flit.retry.quiet
  waits_for_ack := flit.retry.waitsForAck
  events := flit.retry.events
  crc_error := flit.retry.crcError
  lost_place := flit.retry.lostPlace
  bad_number := flit.retry.badNumber
  inject := onClk(inject_in)
  is_raw := onClk(is_raw_in)
  flit.isRaw := is_raw
  flit.injection.regs := inject
  inject_busy := flit.injection.busy
  parity_tx := onClk(parity_tx_in)
  parity_rx := onClk(parity_rx_in)
  parity_inserts := onClk(parity_inserts_in)
  flit.parity.control.tx := parity_tx
  flit.parity.control.rx := parity_rx
  flit.parity.control.inserts := parity_inserts
  parity_follows := flit.parity.control.follows
  parity_errors := flit.parity.errors
  tx_shut := dut.io.state.txGateSettled && !dut.io.state.txGateCmd
  rx_shut := dut.io.state.rxShut

  dut.io.fdi.lpIrdy := fdi_irdy
  dut.io.fdi.lpValid := fdi_valid
  dut.io.fdi.lpData := fdi_data
  fdi_trdy := dut.io.fdi.plTrdy
  rdi_irdy := dut.io.rdi.lpIrdy
  rdi_valid := dut.io.rdi.lpValid
  rdi_data := dut.io.rdi.lpData
  dut.io.rdi.plTrdy := rdi_trdy

  dut.io.rdi.plValid := rdi_rx_valid
  dut.io.rdi.plData := rdi_rx_data
  dut.io.rdi.plError := rdi_rx_error
  fdi_rx_valid := dut.io.fdi.plValid
  fdi_rx_data := dut.io.fdi.plData
  fdi_rx_error := dut.io.fdi.plError
  flit_cancel := dut.io.fdi.flit.get.cancel
  flit_end := dut.io.fdi.flit.get.end
  flit_drop := dut.io.fdi.flit.get.drop
}
