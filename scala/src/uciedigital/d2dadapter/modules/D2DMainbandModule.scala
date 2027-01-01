package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{FdiParams, RdiParams, UcieTiming}
import edu.berkeley.cs.uciedigital.utils._

/** Adapter's mainband path between FDI and RDI. Words pass in the same cycle,
  * and none is stored.
  *
  *   - Word from FDI goes out on RDI, or is dropped while the sink is open. The
  *     gate and the sink are never open together.
  *   - No word or error reaches FDI while the receive path is shut, which
  *     `rxShut` reports. It opens without an edge of rxDivClk, as that may be
  *     stopped. It may open only while no word is due, or that word can be
  *     lost.
  *   - Flit formats insert the header and the CRC without an added cycle.
  *
  * Transmit words run on txDivClk, received words on rxDivClk and the controls
  * on the Adapter's clock. With separate clocks RDI has to raise pl_trdy after
  * a stall that ends in Active without waiting for lp_irdy, or `txAnswered`
  * never rises and FDI stays stalled.
  */
class D2DMainbandModule(
    val fdiParams: FdiParams,
    val rdiParams: RdiParams,
    val separateDivClocks: Boolean,
    val mbSerializerRatio: Int,
    val flits: FlitParams
) extends Module {
  val io = IO(new Bundle {
    val clkRst = new MainbandClkRstIO
    val state = new D2DMainbandStateIO(flits)
    val rdi = new Bundle {
      val lpIrdy = Output(Bool())
      val lpValid = Output(Bool())
      val lpData = Output(Bits((8 * rdiParams.nBytes).W))
      val plTrdy = Input(Bool())
      val plStallReq = Input(Bool())

      val plValid = Input(Bool())
      val plData = Input(Bits((8 * rdiParams.nBytes).W))
      val plError = Input(Bool())
    }
    val fdi = new Bundle {
      val lpIrdy = Input(Bool())
      val lpValid = Input(Bool())
      val lpData = Input(Bits((8 * fdiParams.nBytes).W))
      val plTrdy = Output(Bool())

      val plValid = Output(Bool())
      val plData = Output(Bits((8 * fdiParams.nBytes).W))
      val plError = Output(Bool())
      val flit = if (flits.built) Some(new FlitVerdict) else None
    }
  })

  // With one clock the crossings are wires. Otherwise the resets are
  // asynchronous, to reach a domain whose clock is stopped.
  val bypass = !separateDivClocks
  val ctrlClock = clock
  val ctrlReset = reset.asBool
  val txClock = if (separateDivClocks) io.clkRst.txDivClk else ctrlClock
  val txReset: Reset =
    if (separateDivClocks) io.clkRst.txDivRst.asAsyncReset else ctrlReset
  val rxClock = if (separateDivClocks) io.clkRst.rxDivClk else ctrlClock
  val rxReset: Reset =
    if (separateDivClocks) io.clkRst.rxDivRst.asAsyncReset else ctrlReset

  def crossing(hasEcho: Boolean = false): SettledLevel = {
    val s = Module(new SettledLevel(bypass = bypass, hasEcho = hasEcho))
    s.io.dstClock := txClock
    s.io.dstReset := txReset.asBool
    s
  }

  // With a flit format the gate shuts later than its level
  val txGate = crossing(hasEcho = flits.built)
  val txSink = crossing()

  // One waits while the other changes, or txDivClk could see both open
  txGate.io.desired := io.state.txGate &&
    !(txSink.io.cmd && !txSink.io.settled)
  txSink.io.desired := io.state.txSink &&
    !(txGate.io.cmd && !txGate.io.settled)
  io.state.txGateCmd := txGate.io.cmd
  io.state.txGateSettled := txGate.io.settled
  io.state.txSinkCmd := txSink.io.cmd
  io.state.txSinkSettled := txSink.io.settled

  // Shows after a stall that RDI stays in Active. lp_irdy asks without a word,
  // as a PHY may wait for it. It has to fall in the same cycle as RDI's Active,
  // which a separate clock can't do, so pl_trdy then has to rise without it.
  val txAsk = crossing()
  val txAsking = withClockAndReset(txClock, txReset) {
    txAsk.io.out && Sync3.from(ctrlClock, ctrlReset)(
      io.state.rdiActive,
      bypass = bypass
    )
  }

  // pl_trdy may pulse for one cycle before the question arrives, so any pl_trdy
  // since the end of the stall counts. A PHY that leaves Active keeps it low
  // from there on.
  val answered = withClockAndReset(txClock, txReset) {
    val sinceStall = RegInit(false.B)
    sinceStall := !io.rdi.plStallReq && (sinceStall || io.rdi.plTrdy)
    RegNext(txAsking && sinceStall, false.B)
  }
  val answerSeen = Sync3(answered, bypass = bypass)

  // Waits until the last answer is gone
  txAsk.io.desired := io.state.txAsk && (txAsk.io.cmd || !answerSeen)
  io.state.txAnswered := txAsk.io.cmd && answerSeen
  io.state.txAskShut := txAsk.io.settled && !txAsk.io.cmd

  // ===========================================================================
  // Transmit path
  // ===========================================================================
  // The 68B format has its own path
  val formats256B = flits.formats - FlitFormatNumber.Flit68B
  val retryBeats = RetryTx.beats(fdiParams.nBytes, flits)
  val flitTx =
    if (flits.built)
      Some(withClockAndReset(txClock, txReset) {
        Module(new FlitTx(fdiParams.nBytes, formats256B))
      })
    else None
  val flit68Tx = Option.when(flits.has68B)(
    withClockAndReset(txClock, txReset) {
      Module(new Flit68Tx(fdiParams.nBytes, retryBeats))
    }
  )

  val parityTx = Option.when(flits.built)(
    withClockAndReset(txClock, txReset) {
      Module(new LinkParityTx(rdiParams.nBytes))
    }
  )

  // Each Link starts with new sequence numbers. A reset, as the clocks may be
  // stopped.
  def withLinkReset(domain: Reset): Reset =
    if (bypass) ctrlReset || io.state.flit.get.retry.clear
    else (domain.asBool || io.state.flit.get.retry.clear).asAsyncReset
  val retryTx =
    if (flits.built)
      Some(withClockAndReset(txClock, withLinkReset(txReset)) {
        Module(new RetryTx(fdiParams.nBytes, flits))
      })
    else None

  // 68B path is in use, on each side's clock
  val on68Tx = Option.when(flits.has68B)(WireDefault(false.B))
  val on68Rx = Option.when(flits.has68B)(WireDefault(false.B))
  def unless68(level: Bool, on68: Option[Bool]): Bool =
    on68.foldLeft(level)(_ && !_)
  def pick[M, T <: Data](of256B: T, path: Option[M], on68: Option[Bool])(
      of68B: M => T
  ): T = path.zip(on68).foldLeft(of256B) { case (rest, (p, on)) =>
    Mux(on, of68B(p), rest)
  }

  val irdyAsks = if (bypass) txAsking else false.B
  flitTx match {
    case Some(tx) =>
      val engine = retryTx.get.io
      if (flits.has68B) {
        RetryFlitIO.share(
          engine.flit,
          tx.io.retry,
          flit68Tx.get.io.retry,
          on68Tx.get
        )
        engine.rowPerFlit.foreach(_ := on68Tx.get)
      } else tx.io.retry <> engine.flit
      tx.io.open := unless68(txGate.io.out, on68Tx)
      tx.io.sink := unless68(txSink.io.out, on68Tx)
      txGate.io.echo.foreach(
        _ := flit68Tx.foldLeft(tx.io.busy || parityTx.get.io.busy)(
          _ || _.io.busy
        )
      )
      tx.io.fdi.irdy := io.fdi.lpIrdy
      tx.io.fdi.valid := io.fdi.lpValid
      tx.io.fdi.data := io.fdi.lpData
      io.fdi.plTrdy := pick(tx.io.fdi.trdy, flit68Tx, on68Tx)(_.io.fdi.trdy)

      // Parity goes between the flits of both paths
      val parity = parityTx.get.io
      parity.sink := txSink.io.out
      parity.irdy := pick(tx.io.rdi.irdy, flit68Tx, on68Tx)(_.io.rdi.irdy)
      parity.valid := pick(tx.io.rdi.valid, flit68Tx, on68Tx)(_.io.rdi.valid)
      parity.data := pick(tx.io.rdi.data, flit68Tx, on68Tx)(_.io.rdi.data)
      parity.rdi.trdy := io.rdi.plTrdy
      io.rdi.lpIrdy := parity.rdi.irdy || irdyAsks
      io.rdi.lpValid := parity.rdi.valid
      io.rdi.lpData := parity.rdi.data
      tx.io.rdi.trdy := parity.trdy
      flit68Tx.foreach { tx68 =>
        tx68.io.on := on68Tx.get
        tx68.io.open := txGate.io.out
        tx68.io.sink := txSink.io.out
        tx68.io.fdi.irdy := io.fdi.lpIrdy
        tx68.io.fdi.valid := io.fdi.lpValid
        tx68.io.fdi.data := io.fdi.lpData
        tx68.io.rdi.trdy := parity.trdy
      }
    case None =>
      // lp_data has no gate, as it counts only with lp_valid
      io.rdi.lpData := io.fdi.lpData

      // All three share one gate, so a word is never split. The sink takes a
      // word without sending it.
      io.rdi.lpValid := txGate.io.out && io.fdi.lpValid
      io.rdi.lpIrdy := (txGate.io.out && io.fdi.lpIrdy) || irdyAsks
      io.fdi.plTrdy := (txGate.io.out && io.rdi.plTrdy) || txSink.io.out
  }

  // ===========================================================================
  // Receive path
  // ===========================================================================
  // A stopped clock may bring a word with its first edge, so the gate opens
  // without one. `rxShut` comes before pl_rx_active_req falls.
  val rxQuietMax = UcieTiming.parkedAfterCycles(mbSerializerRatio)
  val rxGate = Module(
    new MainbandRxGate(bypass, Option.when(flits.built)(rxQuietMax))
  )
  rxGate.io.want := io.state.rxWanted
  if (bypass) {
    rxGate.io.clockParked := false.B
    rxGate.io.clockAlive := false.B
  } else {
    val rxClockWatch = Module(
      new ClockWatch(rxQuietMax, hasStill = flits.built)
    )
    rxClockWatch.io.watchedClock := rxClock
    rxClockWatch.io.watchedReset := rxReset.asBool
    rxGate.io.clockParked := rxClockWatch.io.parked
    rxGate.io.clockAlive := rxClockWatch.io.alive
    rxGate.io.tail.zip(rxClockWatch.io.still).foreach { case (tail, still) =>
      tail.still := still
    }
  }

  if (flits.built) {
    // Clears what a cut flit left behind
    val isShut =
      if (bypass) WireDefault(false.B) else WireDefault(rxGate.io.shut)
    val flitReset: Reset = rxGate.io.tail
      .map(tail => (rxReset.asBool || tail.clear).asAsyncReset)
      .getOrElse(ctrlReset || isShut)
    val rx = withClockAndReset(rxClock, flitReset) {
      Module(new FlitRx(fdiParams.nBytes, formats256B))
    }
    val rx68 = Option.when(flits.has68B)(
      withClockAndReset(rxClock, flitReset) {
        Module(new Flit68Rx(fdiParams.nBytes))
      }
    )
    val rxDevice = withClockAndReset(rxClock, rxReset) {
      MainbandRxGate.device(rxGate.io.active, rxGate.io.parked, bypass)
    }
    rx.io.verdictReset := rxReset
    val flitIsOpen = withClockAndReset(rxClock, flitReset) {
      RegNext(rx.io.openNext, false.B)
    }
    rxGate.io.tail.foreach { tail =>
      withClockAndReset(rxClock, flitReset) {
        tail.busy := RegNext(rx.io.busyNext, false.B)
      }
      tail.isOpen := flitIsOpen
      tail.mayCut := io.state.flit.get.mayCut
    }
    rxGate.io.echo := rxDevice.echo
    if (bypass) isShut := rxGate.io.shut && !rx.io.busy
    io.state.rxShut := isShut

    // Open flit may continue behind the shut gate. All words from RDI's
    // Active have arrived by the time this is known.
    val goesOn = rxGate.io.tail
      .map(_.goesOn)
      .getOrElse(rxGate.io.shut && flitIsOpen)
    rx.io.open := unless68(rxDevice.open, on68Rx)
    val isGone = goesOn && !io.state.rdiActive
    val isOver = if (bypass) isGone else RegNext(isGone, false.B)
    rx.io.over := withClockAndReset(rxClock, flitReset) {
      Sync3(isOver, bypass = bypass)
    }

    val parityRx = withClockAndReset(rxClock, flitReset) {
      Module(new LinkParityRx(rdiParams.nBytes))
    }
    parityRx.io.errorReset := rxReset
    parityRx.io.valid := rxDevice.open && io.rdi.plValid
    parityRx.io.data := io.rdi.plData
    val flitValid = io.rdi.plValid && !parityRx.io.isParity

    rx.io.rdi.valid := flitValid
    rx.io.rdi.data := io.rdi.plData
    rx.io.rdi.error := io.rdi.plError
    io.fdi.plValid := pick(rx.io.fdi.valid, rx68, on68Rx)(_.io.fdi.valid)
    io.fdi.plData := pick(rx.io.fdi.data, rx68, on68Rx)(_.io.fdi.data)
    io.fdi.plError := pick(rx.io.fdi.error, rx68, on68Rx)(_.io.fdi.error)

    // Bypasses the selection, as a cancel can still be due when the next Link
    // uses the other path. The 68B format has none.
    io.fdi.flit.foreach { verdict =>
      verdict := pick(rx.io.verdict, rx68, on68Rx)(_.io.verdict)
      verdict.cancel := rx.io.verdict.cancel
    }
    rx68.foreach { rx =>
      rx.io.on := on68Rx.get
      rx.io.open := rxDevice.open
      rx.io.rdi.valid := flitValid
      rx.io.rdi.data := io.rdi.plData
      rx.io.rdi.error := io.rdi.plError
    }

    // Changes only while all gates are shut. The receive side needs no clock
    // edge for it, as rxDivClk may be stopped until the first word.
    val state = io.state.flit.get
    val inUse = RegInit(0.U.asTypeOf(state.format))
    val gatesShut = isShut &&
      txGate.io.settled && !txGate.io.cmd &&
      txSink.io.settled && !txSink.io.cmd
    when(gatesShut) {
      inUse := state.format
    }
    def without68(format: FlitFormatLevels): FlitFormatLevels =
      if (flits.has68B) format.only256B else format
    rx.io.format := without68(inUse)
    on68Rx.foreach(_ := inUse.is68B)

    val settled = state.format.asUInt === inUse.asUInt
    val inUseTx = WireDefault(0.U.asTypeOf(state.format))
    val txFollows = for {
      ((_, level), (_, levelTx)) <- inUse.levels.zip(inUseTx.levels)
    } yield {
      val cross = crossing()
      cross.io.desired := level
      levelTx := cross.io.out
      cross.io.settled && cross.io.cmd === level
    }
    flitTx.foreach(_.io.format := without68(inUseTx))
    on68Tx.foreach(_ := inUseTx.is68B)

    // Clock may stop right after the word with the error
    def fromRx(event: Bool): Bool = {
      val events = Module(new EventCrossing(bypass, hasRearm = true))
      events.io.srcClock := rxClock
      events.io.srcReset := rxReset.asBool
      events.io.event := event
      events.io.rearm.zip(rxGate.io.tail).foreach { case (rearm, tail) =>
        rearm := tail.clear
      }
      events.io.report
    }
    val flitError = fromRx(pick(rx.io.flitError, rx68, on68Rx)(_.io.flitError))

    // =========================================================================
    // Retry
    // =========================================================================
    val retry = state.retry
    val engine = retryTx.get.io.control
    val retryOn = RegEnable(retry.on, false.B, gatesShut)
    val rxRetries = rx.io.retry +: rx68.map(_.io.retry).toSeq
    rxRetries.foreach { rxRetry =>
      rxRetry.on := retryOn
      rxRetry.reset := withLinkReset(rxReset)
    }
    rx.io.retry.on := unless68(retryOn, on68Rx)
    def fromRetry[T <: Data](of: FlitRxRetryIO => T): T =
      pick(of(rx.io.retry), rx68, on68Rx)(path => of(path.io.retry))
    retry.crcError := fromRx(fromRetry(_.crcError))
    retry.lostPlace := fromRx(fromRetry(_.lostPlace))

    // Remote never pauses within a flit, so an open flit has lost a word
    // once the clock rests or, if it runs, a timer ends. With Retry this leads
    // to a Retrain, whose training brings the edges that end the flit,
    // otherwise to LinkError. After RDI has left Active a cut flit isn't an
    // error.
    def rises(level: Bool) = level && !RegNext(level, false.B)
    val tookTooLong = goesOn &&
      PhyTimers.expired(PhyTimers.cyclesWaited(goesOn), state.timeoutCycles)
    val waits = io.state.rdiActive && !state.mayCut &&
      (tookTooLong || rxGate.io.tail.map(_.waits).getOrElse(false.B))
    retry.lostWord := rises(waits && retryOn)
    state.error := flitError || rises(waits && !retryOn)
    retry.badNumber := fromRx(fromRetry(_.badNumber))

    def toTx(level: Bool): SettledLevel = {
      val cross = crossing()
      cross.io.desired := level
      cross
    }
    val onTx = toTx(retryOn)
    flitTx.get.io.retryOn := onTx.io.out
    flit68Tx.foreach(_.io.retryOn := onTx.io.out)
    engine.on := onTx.io.out
    val onFollows = retryOn === retry.on && onTx.io.settled &&
      onTx.io.cmd === retryOn

    // Changes while all gates are shut, so the receive side needs no clock edge
    val epoch = RegInit(false.B)
    val epochFlips = gatesShut && !RegNext(gatesShut, true.B)
    when(epochFlips) {
      epoch := !epoch
    }
    rxRetries.foreach(_.epoch := epoch)
    val epochTx = toTx(epoch)
    engine.epoch := epochTx.io.out

    // Gate opens once the settings have arrived and the last flit is out
    val hold = toTx(io.state.txGate)
    val held = hold.io.cmd || !hold.io.settled
    val settings = RegEnable(
      retry.settings,
      0.U.asTypeOf(retry.settings),
      !held && txGate.io.settled && !txGate.io.cmd
    )
    def settingsAtTx = withClockAndReset(txClock, txReset) {
      Sync3.word(settings.asUInt, bypass = bypass)
    }.asTypeOf(retry.settings)
    if (flits.has68B) {
      val atTx = settingsAtTx
      engine.settings.flitTime := atTx.flitTime
      engine.settings.ignoreTime := atTx.ignoreTime
      flit68Tx.get.io.fillNops := atTx.fillNops.get
    } else engine.settings := settingsAtTx
    when(
      !(hold.io.cmd && hold.io.settled && !epochFlips &&
        epochTx.io.settled && epochTx.io.cmd === epoch &&
        (txGate.io.cmd || txGate.io.settled))
    ) {
      txGate.io.desired := false.B
    }

    engine.open := txGate.io.out
    engine.payloadOpen := toTx(retry.payloadOpen).io.out
    engine.mayStart := toTx(retry.mayStart).io.out
    retry.quiet := Sync3(engine.quiet, bypass = bypass)
    retry.waitsForAck := Sync3(engine.waitsForAck, bypass = bypass)
    val records = withClockAndReset(txClock, withLinkReset(txReset)) {
      Module(new FlitRecordQueue(bypass))
    }
    records.io.srcClock := rxClock
    records.io.srcReset := withLinkReset(rxReset).asBool
    records.io.in := fromRetry(_.record)
    retryTx.get.io.record := records.io.out

    // Lost record is an internal error, like a damaged buffer row
    val engineEvents = WireDefault(engine.events)
    engineEvents.bufferError := engine.events.bufferError ||
      records.io.overflow
    retry.events := VecInit(engineEvents.asUInt.asBools.map { event =>
      val events = Module(new EventCrossing(bypass))
      events.io.srcClock := txClock
      events.io.srcReset := txReset.asBool
      events.io.event := event
      events.io.report
    }).asTypeOf(new RetryEvents)

    // Changes only while the gates are shut, and both sides then start a new
    // count. A Retrain can come before a requested gate has opened.
    val parity = state.parity
    val wanted =
      Cat(parity.control.tx, parity.control.rx, parity.control.inserts)
    val noneWanted =
      !io.state.txGate && !io.state.txSink && !io.state.rxWanted
    val isTaken = gatesShut && noneWanted
    val parityInUse = RegEnable(wanted, 0.U, isTaken)

    // Setting that changes and changes back also shuts the gates
    val hasChanged = RegInit(false.B)
    hasChanged := !isTaken && (hasChanged || parityInUse =/= wanted)
    val parityOnTx = crossing()
    parityOnTx.io.desired := parityInUse(4)
    parityTx.get.io.on := parityOnTx.io.out
    parityTx.get.io.inserts := parityInUse(2, 0)
    parityRx.io.on := parityInUse(3)
    parityRx.io.inserts := parityInUse(2, 0)
    parity.control.follows := parityInUse === wanted && !hasChanged &&
      parityOnTx.io.settled && parityOnTx.io.cmd === parityInUse(4)

    // Each bit is high for half a block, so none is missed. One that arrives a
    // clock later is reported separately.
    val errorBytes = Sync3.word(parityRx.io.errors, bypass = bypass)
    parity.errors := errorBytes & (~RegNext(errorBytes, 0.U)).asUInt

    val injection = Module(new CrcInjection(bypass))
    injection.io.regs := state.injection.regs
    injection.io.hasFlits := inUse.isFlit
    injection.io.isRaw := state.isRaw
    state.injection.busy := injection.io.busy
    injection.io.txClock := txClock
    injection.io.txReset := txReset.asBool

    // Path that isn't in use has no flit
    val paths = flitTx.get.io.injection +: flit68Tx.map(_.io.injection).toSeq
    paths.foreach(_.flip := injection.io.flit.flip)
    injection.io.flit.free := paths.map(_.free).reduce(_ && _)
    injection.io.flit.done := paths.map(_.done).reduce(_ || _)

    state.ready := txFollows.foldLeft(settled && onFollows)(_ && _)
  } else {
    val rxDevice = withClockAndReset(rxClock, rxReset) {
      MainbandRxGate.device(rxGate.io.active, rxGate.io.parked, bypass)
    }
    rxGate.io.echo := rxDevice.echo
    io.state.rxShut := rxGate.io.shut

    // PHY may raise pl_error without a word, so it has the same gate
    io.fdi.plData := io.rdi.plData
    io.fdi.plValid := rxDevice.open && io.rdi.plValid
    io.fdi.plError := rxDevice.open && io.rdi.plError
  }
}
