package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.utils.ResetRRArbiter

/** Decodes the destination of a packet, and finds an undefined sender or
  * destination.
  */
object SidebandSwitch {
  def getDstLayer(msg: UInt): UInt = msg(57, 56)
  def isRemote(msg: UInt): Bool = msg(58) === 1.U

  // Sender or destination that the spec doesn't define between the dies.
  // Senders are an Adapter, a Physical Layer or a management port. A message
  // goes to one of these, a completion to the Adapter. Requests aren't checked,
  // as the module that serves them answers with UR.
  def undefinedRemote(msg: UInt): Bool = {
    val opcode = msg(4, 0)
    val message = SBM.isReqRespMessage(opcode)
    val completion = SBM.isRegAccessComplete(opcode)
    val srcid = msg(31, 29)
    val senderDefined = srcid =/= 0.U && srcid < 4.U
    ((message || completion) && !senderDefined) ||
    (message && getDstLayer(msg) === 0.U) ||
    (completion && getDstLayer(msg) =/= LayerId.d2d.U)
  }

  // RAW words bypass the switch, and all messages are for the Physical Layer
  def misroutedRaw(msg: UInt): Bool =
    SBM.isReqRespMessage(msg(4, 0)) && (undefinedRemote(msg) ||
      !isRemote(msg) || getDstLayer(msg) =/= LayerId.logPhy.U)
}

/** Routes packets between a layer and the layers above and below it. Each goes
  * to one port or is dropped, which is reported for the side it came from. The
  * two sources of a port alternate.
  *
  *   - Messages go by their destination.
  *   - Register requests of the remote go to the Adapter, which has the
  *     registers, whatever destination they name.
  *   - Completions go by destination only on the link, as it is reserved on FDI
  *     and RDI.
  *   - Undefined sender or destination is an error. This layer's own packets
  *     aren't checked for their sender.
  *
  * Only complete packets of defined kinds may enter, as the switch decides by
  * the header alone. Any other packet could reach any port.
  */
class SidebandSwitch(
    layerId: Int,
    upperIds: Seq[Int],
    lowerIds: Seq[Int],
    sbMsgWidth: Int,
    routeRemoteRegRequestsToUpper: Boolean = false,
    routeRegAccessToCurrent: Boolean = false,
    routeUpperRegRequestsToCurrent: Boolean = false,
    onlyCompletionsFromLower: Boolean = false
) extends Module {
  import SidebandSwitch._

  require(
    !(routeRemoteRegRequestsToUpper && routeRegAccessToCurrent),
    "Only one lower-ingress register routing override may be enabled"
  )

  val io = IO(new Bundle {
    val upperLayer = new Bundle {
      val from = Flipped(Decoupled(UInt(sbMsgWidth.W)))
      val to = Decoupled(UInt(sbMsgWidth.W))

      // Incoming packet is a register request for this layer
      val requestToCurr = Output(Bool())
    }
    val currLayer = new Bundle {
      val from = Flipped(Decoupled(UInt(sbMsgWidth.W)))
      val to = Decoupled(UInt(sbMsgWidth.W))

      // Outgoing packet came from the upper layer
      val toFromUpper = Output(Bool())
    }
    val lowerLayer = new Bundle {
      val from = Flipped(Decoupled(UInt(sbMsgWidth.W)))
      val to = Decoupled(UInt(sbMsgWidth.W))
    }

    val err = new Bundle {
      val invalidRouteUpper = Output(Bool())
      val invalidRouteCurr = Output(Bool())
      val invalidRouteLower = Output(Bool())
    }
  })

  def matchesAnyId(dstId: UInt, idList: Seq[Int]): Bool = {
    idList.map(id => dstId === id.U(2.W)).foldLeft(false.B)(_ || _)
  }

  val arbiterToCurrLayer = Module(new ResetRRArbiter(UInt(sbMsgWidth.W), 2))
  val arbiterToUpperLayer = Module(new ResetRRArbiter(UInt(sbMsgWidth.W), 2))
  val arbiterToLowerLayer = Module(new ResetRRArbiter(UInt(sbMsgWidth.W), 2))

  io.currLayer.to <> arbiterToCurrLayer.io.out
  io.currLayer.toFromUpper := arbiterToCurrLayer.io.chosen === 0.U
  io.upperLayer.to <> arbiterToUpperLayer.io.out
  io.lowerLayer.to <> arbiterToLowerLayer.io.out

  // The Adapter answers all requests of the Protocol Layer, also for the
  // Physical Layer and undefined destinations. The remote's registers are
  // reached through the mailbox, so the Physical Layer passes on only what the
  // Adapter sends.
  val upperRegRequest = SBM.isRegAccessRequest(io.upperLayer.from.bits(4, 0))
  val upperToCurr = routeUpperRegRequestsToCurrent.B && upperRegRequest
  val upperToLower = !routeUpperRegRequestsToCurrent.B &&
    isRemote(io.upperLayer.from.bits) &&
    !undefinedRemote(io.upperLayer.from.bits)
  val upperMalformed = !(upperToCurr || upperToLower)
  io.upperLayer.requestToCurr := upperToCurr

  arbiterToCurrLayer.io.in(0).valid := io.upperLayer.from.valid && upperToCurr
  arbiterToCurrLayer.io.in(0).bits := io.upperLayer.from.bits

  arbiterToLowerLayer.io.in(0).valid := io.upperLayer.from.valid && upperToLower
  arbiterToLowerLayer.io.in(0).bits := io.upperLayer.from.bits

  // Without a valid destination, taken and dropped
  io.upperLayer.from.ready := Mux(
    upperToCurr,
    arbiterToCurrLayer.io.in(0).ready,
    Mux(upperToLower, arbiterToLowerLayer.io.in(0).ready, true.B)
  )

  io.err.invalidRouteUpper := io.upperLayer.from.valid && upperMalformed

  val lowerOpcode = io.lowerLayer.from.bits(4, 0)
  val lowerDst = getDstLayer(io.lowerLayer.from.bits)

  // Always to the Adapter, which also answers requests that it can't serve
  val lowerRegRequest = SBM.isRegAccessRequest(lowerOpcode)
  val forceLowerToUpper = routeRemoteRegRequestsToUpper.B && lowerRegRequest
  val lowerCompletion = SBM.isRegAccessComplete(lowerOpcode)

  // On RDI and FDI a completion is identified by its tag, as its dstid is
  // reserved. Where only completions are accepted, the node has already dropped
  // all others.
  val forceLowerToCurr =
    (routeRegAccessToCurrent.B && (lowerRegRequest || lowerCompletion)) ||
      onlyCompletionsFromLower.B

  // Messages come from the remote, and so do completions on the link. One
  // without a remote or valid destination is undefined.
  val lowerUndefined =
    (SBM.isReqRespMessage(lowerOpcode) || lowerCompletion) &&
      (!isRemote(io.lowerLayer.from.bits) ||
        undefinedRemote(io.lowerLayer.from.bits))

  // Remote must not reach the Protocol Layer
  val lowerToCurr = forceLowerToCurr ||
    (!forceLowerToUpper && !lowerUndefined && lowerDst === layerId.U)
  val lowerToUpper = forceLowerToUpper || (!routeRegAccessToCurrent.B &&
    !lowerUndefined && matchesAnyId(lowerDst, upperIds))
  val lowerMalformed = !(lowerToCurr || lowerToUpper)

  arbiterToCurrLayer.io.in(1).valid := io.lowerLayer.from.valid && lowerToCurr
  arbiterToCurrLayer.io.in(1).bits := io.lowerLayer.from.bits

  arbiterToUpperLayer.io.in(0).valid := io.lowerLayer.from.valid && lowerToUpper
  arbiterToUpperLayer.io.in(0).bits := io.lowerLayer.from.bits

  io.lowerLayer.from.ready := Mux(
    lowerToCurr,
    arbiterToCurrLayer.io.in(1).ready,
    Mux(lowerToUpper, arbiterToUpperLayer.io.in(0).ready, true.B)
  )

  io.err.invalidRouteLower := io.lowerLayer.from.valid && lowerMalformed

  val currToUpper = !isRemote(io.currLayer.from.bits) &&
    matchesAnyId(getDstLayer(io.currLayer.from.bits), upperIds)
  val currToLower = isRemote(io.currLayer.from.bits) ||
    matchesAnyId(getDstLayer(io.currLayer.from.bits), lowerIds)
  val currMalformed = !(currToUpper || currToLower)

  arbiterToUpperLayer.io.in(1).valid := io.currLayer.from.valid && currToUpper
  arbiterToUpperLayer.io.in(1).bits := io.currLayer.from.bits

  arbiterToLowerLayer.io.in(1).valid := io.currLayer.from.valid && currToLower
  arbiterToLowerLayer.io.in(1).bits := io.currLayer.from.bits

  io.currLayer.from.ready := Mux(
    currToUpper,
    arbiterToUpperLayer.io.in(1).ready,
    Mux(currToLower, arbiterToLowerLayer.io.in(1).ready, true.B)
  )

  io.err.invalidRouteCurr := io.currLayer.from.valid && currMalformed
}
