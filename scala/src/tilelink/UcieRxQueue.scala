package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.utils.Sync3
import freechips.rocketchip.util.{
  AsyncQueue,
  AsyncQueueParams,
  ResetCatchAndSync
}

/** Carries received words from the receive clock to the chip's clock.
  *
  * Received words can't be stalled. If the queue is full, a word is lost,
  * `overflow` goes high, and all later words are discarded, as they would be
  * out of step.
  *
  * LinkError can shut the receive path on the same edge that writes a word,
  * which can corrupt the write pointer. `drop` blocks the output before a false
  * word can reach it, and `clear` then restarts the queue.
  *
  * Integration requirements:
  *   - Wires of both crossings are shorter than one period of the faster clock.
  *   - Reset of the chip's side also resets the controller, or queued words are
  *     lost.
  *   - Both clocks have at least 16 edges during training, so that both sides
  *     of the queue can restart.
  */
class UcieRxQueue[T <: Data](gen: T, params: AsyncQueueParams)
    extends RawModule {
  // `drop` takes three flops, so a word has to take as many
  require(params.sync >= 3, "a word could overtake the end of its Link")
  require(params.safe, "one side of the queue restarts without the other")

  val rxClock = IO(Input(Clock()))
  val rxReset = IO(Input(Bool()))
  val chipClock = IO(Input(Clock()))
  val chipReset = IO(Input(Bool()))

  val in = IO(Flipped(Valid(gen)))
  val out = IO(Decoupled(gen))

  // Flops of the control clock. Between LinkError and the next Active there is
  // training, which gives rxClock the edges to leave its reset.
  val drop = IO(Input(Bool()))
  val clear = IO(Input(Bool()))

  // On rxClock. Only the controller's reset clears it.
  val overflow = IO(Output(Bool()))

  val queue = Module(new AsyncQueue(gen, params))

  queue.io.enq_clock := rxClock
  queue.io.enq_reset := rxReset || ResetCatchAndSync(rxClock, clear)
  queue.io.enq.valid := in.valid && !overflow
  queue.io.enq.bits := in.bits
  withClockAndReset(rxClock, rxReset.asAsyncReset) {
    val lost = RegInit(false.B)
    when(in.valid && !queue.io.enq.ready) { lost := true.B }
    overflow := lost
  }

  // Without a clock edge, as the queue's own flops
  withClockAndReset(chipClock, chipReset.asAsyncReset) {
    val dropHere = Sync3(drop, true.B)
    queue.io.deq_clock := chipClock
    queue.io.deq_reset := chipReset || Sync3(clear, false.B)
    // Still drained, or the words of a dying Link would raise `overflow`
    queue.io.deq.ready := out.ready || dropHere
    out.valid := queue.io.deq.valid && !dropHere
    out.bits := queue.io.deq.bits
  }
}
