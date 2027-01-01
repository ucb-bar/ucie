package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandPriorityQueueDepths

/** Sorts packets into one queue for each kind. Messages leave first, then
  * completions, register requests and all others, so messages and completions
  * never wait behind a queued request. A packet for a full queue still blocks
  * the input.
  */
class SidebandPriorityQueue(
    sbMsgWidth: Int,
    depths: SidebandPriorityQueueDepths
) extends Module {
  val io = IO(new Bundle {
    val enq = Flipped(Decoupled(UInt(sbMsgWidth.W)))
    val deq = Decoupled(UInt(sbMsgWidth.W))
    val flushRegAccessCompletion = Input(Bool())
    val flushRegAccessRequest = Input(Bool())
  })

  // Same order as in EnqueueArbiter below
  val priorityDepths = Seq(
    depths.messageRequestOrResponse,
    depths.regAccessCompletion,
    depths.regAccessRequest,
    depths.other
  )

  val queues = priorityDepths.zipWithIndex.map { case (depth, index) =>
    Module(
      new Queue(
        UInt(sbMsgWidth.W),
        depth,
        hasFlush = index == 1 || index == 2
      )
    )
  }

  queues.zipWithIndex.foreach { case (q, index) =>
    q.io.flush.foreach(
      _ := (if (index == 1) io.flushRegAccessCompletion
            else io.flushRegAccessRequest)
    )
  }

  val enqArbiter = Module(new EnqueueArbiter(sbMsgWidth, queues.length))
  enqArbiter.io.in <> io.enq

  for (i <- queues.indices) {
    queues(i).io.enq <> enqArbiter.io.out(i)
  }

  val deqArbiter = Module(new Arbiter(UInt(sbMsgWidth.W), queues.length))

  for (i <- queues.indices) {
    deqArbiter.io.in(i) <> queues(i).io.deq
  }

  io.deq <> deqArbiter.io.out
}

/** Selects the queue for a packet by its opcode. */
class EnqueueArbiter(sbMsgWidth: Int, numQueues: Int) extends Module {
  val io = IO(new Bundle {
    val in = Flipped(Decoupled(UInt(sbMsgWidth.W)))
    val out = Vec(numQueues, Decoupled(UInt(sbMsgWidth.W)))
  })

  io.out.foreach(_.bits := io.in.bits)

  val opcode = io.in.bits(4, 0)
  val isReqRespMessage = SBM.isReqRespMessage(opcode)
  val isAccComplete = SBM.isRegAccessComplete(opcode)
  val isAccRequest = SBM.isRegAccessRequest(opcode)
  val isOther = !(isReqRespMessage || isAccComplete || isAccRequest)

  io.out(0).valid := io.in.valid && isReqRespMessage
  io.out(1).valid := io.in.valid && isAccComplete
  io.out(2).valid := io.in.valid && isAccRequest
  io.out(3).valid := io.in.valid && isOther

  io.in.ready := (isReqRespMessage && io.out(0).ready) ||
    (isAccComplete && io.out(1).ready) ||
    (isAccRequest && io.out(2).ready) ||
    (isOther && io.out(3).ready)
}
