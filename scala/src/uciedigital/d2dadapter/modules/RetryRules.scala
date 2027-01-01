package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._

/** Flit sequence numbers from 1 to 255. 0 means no number. */
object RetryNumber {
  val width = 8
  val last = 255
  val first = 1

  def next(n: UInt): UInt = Mux(n === last.U, first.U(width.W), n + 1.U)
  def prev(n: UInt): UInt = Mux(n === first.U, last.U(width.W), n - 1.U)

  // Steps from one number to the other, 0 to 254
  def steps(from: UInt, to: UInt): UInt = {
    val difference = Cat(0.U(1.W), to) - Cat(0.U(1.W), from)
    difference(width - 1, 0) - difference(width)
  }
}

/** Rules of Retry from the PCIe Base Specification, with UCIe's changes. */
object RetryRules {
  import RetryNumber._

  // Codes of the Replay Command
  val explicitNumber = 0.U(2.W)
  val ack = 1.U(2.W)
  val nak = 2.U(2.W)
  def commandDefined(command: UInt): Bool = command =/= 3.U

  // After reset, as if the last number had been acknowledged
  val firstNumber = first
  val nothingAcked = last
  val maxUnacked = 127

  // Half of all numbers count as behind the last good one, half as ahead
  val duplicateRange = 127

  // Repeated, so that a lost Nak doesn't cost a timeout
  val naksInRow = 3

  // Flit times without an Ack before a replay
  val timeoutCountWidth = 9
  val timeoutFlits = 375

  // Three replays without any Ack lead to a Retrain
  val triesWidth = 3
  val triesPerReplay = 2
  def outOfTries(tries: UInt): Bool = tries >= 6.U

  // Handshake at each entry to Active, and its limit
  val handshakeExplicit = 9
  val handshakeAcks = 3
  val handshakeMaxFlits = 128

  // Added to the round trip before another Nak for the same flit counts
  val ignoreExtraFlits = 2

  // Our own choice, in case the remote missed the last Ack
  val acksAfterNak = 2

  // Valid between the last number acknowledged and the last one sent
  def ackInRange(number: UInt, lastSent: UInt, lastAcked: UInt, max: UInt) =
    steps(number, lastSent) <= max && steps(lastAcked, number) <= max

  // State of the receive side between two flits
  class RxState extends Bundle {
    // Last number taken, which is also the one to acknowledge
    val good = UInt(width.W)

    // Number of the last flit, as far as known
    val count = UInt(width.W)
    val nak = Bool()

    // Every flit is dropped until an explicit number has arrived after a
    // Retrain or a down state
    val inStep = Bool()
  }

  class RxFlit extends Bundle {
    // CRC and all header fields are correct
    val valid = Bool()
    val payload = Bool()
    val command = UInt(2.W)
    val number = UInt(width.W)

    def isExplicit: Bool = command === explicitNumber
    def startsCount: Bool = valid && isExplicit && number =/= 0.U
  }

  // Unreadable flit may have been payload, so it counts as such
  def countOf(state: RxState, flit: RxFlit): UInt = Mux(
    flit.startsCount,
    flit.number,
    Mux(flit.payload || !flit.valid, next(state.count), state.count)
  )

  // Distance behind the last good number. The next number is one ahead, or 254
  // behind.
  def isNext(behind: UInt): Bool = behind === (last - 1).U
  def isDuplicate(behind: UInt): Bool = behind < duplicateRange.U

  class RxDecision extends Bundle {
    val take = Bool()
    val nak = Bool()
    val inStep = Bool()
    val count = UInt(width.W)

    // Duplicate shows that the remote missed our Ack
    val ackDue = Bool()

    // Payload can't have the number 0
    val badNumber = Bool()
  }

  def receive(state: RxState, flit: RxFlit): RxDecision = {
    val d = Wire(new RxDecision)
    val noNumber = flit.isExplicit && flit.number === 0.U
    val counts = flit.valid && !noNumber
    val inStep = state.inStep || flit.startsCount
    val count = countOf(state, flit)
    val behind = steps(count, state.good)
    val follows = isNext(behind)
    val duplicate = isDuplicate(behind)

    d.inStep := inStep
    d.count := Mux(inStep && (counts || !flit.valid), count, state.count)
    d.take := counts && inStep && flit.payload && follows &&
      (!state.nak || flit.isExplicit)
    d.ackDue := d.take || counts && inStep && flit.payload && duplicate
    d.badNumber := flit.valid && flit.payload && noNumber

    // NOP carries the number of the last payload flit, so it can show a
    // missing one
    val nakAfter = Mux(
      flit.payload,
      Mux(state.nak, !d.take, !follows && !duplicate),
      Mux(state.nak, !(flit.isExplicit && behind === 0.U), !duplicate)
    )
    d.nak := Mux(
      !flit.valid,
      state.nak || state.inStep,
      Mux(counts && inStep, nakAfter, state.nak)
    )
    d
  }
}
