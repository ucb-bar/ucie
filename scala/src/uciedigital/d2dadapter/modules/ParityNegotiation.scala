package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.sideband._

/** Parity setting. The mainband takes it while all gates are shut. */
class LinkParityControlIO extends Bundle {
  val tx = Input(Bool())
  val rx = Input(Bool())
  val inserts = Input(UInt(3.W))

  // Mainband uses all three, and its counts are 0
  val follows = Output(Bool())
}

/** Answer to the remote's request, for the responder. */
class ParityAnswerIO extends Bundle {
  val pending = Input(Bool())
  val ack = Output(Bool())
  val nak = Output(Bool())
}

/** Negotiates parity between the flits with the remote.
  *
  *   - Each Retrain ends parity in both directions. It starts again with a new
  *     request and an Ack.
  *   - Software's setting is taken as RDI enters Retrain.
  *   - Our own request keeps RDI in Retrain until it is answered, the remote's
  *     doesn't.
  */
class ParityNegotiation(sbParams: SidebandParams, nBytes: Int) extends Module {
  val io = IO(new Bundle {
    val regs = Input(new LinkParityRegs)
    val timeoutCycles = Input(UInt(UcieTiming.timerWidth.W))
    val hasFlits = Input(Bool())
    val inRetrain = Input(Bool())
    val retrainStarts = Input(Bool())

    // RDI or the LSM is down
    val linkOver = Input(Bool())

    // Down state is agreed, so no timeout may expire
    val goesDown = Input(Bool())

    val rx = new AdapterSbRxIO(sbParams)
    val tx = new AdapterSbTxIO(sbParams)
    val answer = new ParityAnswerIO
    val mainband = Flipped(new LinkParityControlIO)

    // RDI may not be asked for Active yet
    val holdsRetrain = Output(Bool())
    val nakReceived = Output(Bool())
    val timeout = Output(Bool())
  })

  val txOn = RegInit(false.B)
  val rxOn = RegInit(false.B)
  io.mainband.tx := txOn
  io.mainband.rx := rxOn

  val setting =
    RegEnable(io.regs, 0.U.asTypeOf(new LinkParityRegs), io.retrainStarts)
  io.mainband.inserts := setting.inserts
  def usable(regs: LinkParityRegs): Bool =
    io.hasFlits && LinkParity.fits(nBytes, regs.inserts)
  val inRetrain = io.inRetrain && !io.retrainStarts && !io.linkOver
  val isOff = inRetrain && io.mainband.follows

  val asked = RegInit(false.B)
  val left = RegInit(false.B)
  val decided = RegInit(false.B)
  val startsOver = io.retrainStarts || io.linkOver
  val queued =
    new QueuedLinkMessage(io.tx, SBM.PARITY_FEATURE_REQ, startsOver)
  io.tx.drop := queued.drop

  val comesAck = io.rx.valid &&
    AdapterLinkMsg.isRegular(io.rx.bits, SBM.PARITY_FEATURE_ACK)
  val comesNak = io.rx.valid &&
    AdapterLinkMsg.isRegular(io.rx.bits, SBM.PARITY_FEATURE_NAK)
  val stalls = io.rx.valid && (
    AdapterLinkMsg.isStall(io.rx.bits, SBM.PARITY_FEATURE_ACK) ||
      AdapterLinkMsg.isStall(io.rx.bits, SBM.PARITY_FEATURE_NAK)
  )

  // RDI can leave Retrain while our request is open. The answer belongs to that
  // Retrain, so the next request waits for it.
  val open = RegInit(false.B)
  when(io.linkOver) {
    open := false.B
  }.elsewhen(queued.left) {
    open := true.B
  }.elsewhen(comesAck || comesNak) {
    open := false.B
  }

  val wants = setting.txEnable && usable(setting)
  io.tx.valid := isOff && wants && !asked && !decided && !open &&
    !queued.waiting
  io.tx.bits := AdapterLinkMsg.create(SBM.PARITY_FEATURE_REQ)

  val answered = inRetrain && left && !decided
  val accepted = answered && comesAck
  io.nakReceived := answered && comesNak
  when(startsOver) {
    asked := false.B
    left := false.B
    decided := false.B
    txOn := false.B
  }.otherwise {
    when(io.tx.valid && io.tx.rdy) { asked := true.B }
    when(asked && queued.left) { left := true.B }
    when(isOff && !wants || accepted || io.nakReceived) { decided := true.B }
    when(accepted) { txOn := true.B }
  }

  // Request for Active isn't withdrawn. A later request of the remote keeps
  // RDI in Retrain on its own, as the remote waits for our answer.
  val released = RegInit(false.B)
  when(startsOver || !io.inRetrain) {
    released := false.B
  }.elsewhen(isOff && decided) {
    released := true.B
  }
  io.holdsRetrain := io.inRetrain && !released

  // From when the request could leave, and again from when it leaves. Before
  // that, this side waits for its own Protocol Layer.
  val couldAsk = RegInit(false.B)
  couldAsk := inRetrain && (couldAsk || isOff)
  val waiting =
    inRetrain && wants && (couldAsk || isOff) && !decided && !io.goesDown
  val waited = PhyTimers.cyclesWaited(waiting && !queued.left && !stalls)
  io.timeout := waiting && PhyTimers.expired(waited, io.timeoutCycles)

  // Remote's request can arrive before our RDI is in Retrain. It is
  // answered within half of the remote's shortest timeout.
  val answerWaited =
    PhyTimers.cyclesWaited(io.answer.pending && !io.linkOver)
  val tooLate =
    PhyTimers.expired(answerWaited, (io.timeoutCycles >> 1).asUInt)
  val takes = Mux(
    io.inRetrain && !io.retrainStarts,
    setting.rxEnable && usable(setting),
    io.regs.rxEnable && usable(io.regs)
  )
  val refuses = !takes || tooLate || io.goesDown
  when(startsOver) {
    rxOn := false.B
  }.elsewhen(io.answer.pending && isOff && !refuses) {
    rxOn := true.B
  }

  // Ack needs the receive side ready with the new setting, not with the
  // last one
  io.answer.ack := isOff && rxOn
  io.answer.nak := refuses && !(rxOn && io.inRetrain)
}
