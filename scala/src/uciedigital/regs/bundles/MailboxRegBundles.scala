package edu.berkeley.cs.uciedigital.regs

import chisel3._
import chisel3.util.{Decoupled, DecoupledIO}

/** Register request as sent over the sideband. */
class MailboxSbReq extends Bundle {
  val opcode = UInt(5.W)
  val be = UInt(8.W)
  val addr = UInt(24.W)
  val wdata = UInt(64.W)
}

/** Answer to a register request. */
class MailboxSbResp extends Bundle {
  val status = UInt(2.W)
  val rdata = UInt(64.W)
  val header = UInt(64.W)
  val headerValid = Bool()
}

/** Software's accesses to the remote. */
class MailboxToSideband extends Bundle {
  val req: DecoupledIO[MailboxSbReq] = Decoupled(new MailboxSbReq)
  val resp: DecoupledIO[MailboxSbResp] = Flipped(Decoupled(new MailboxSbResp))
}

/** Request to the registers of this die. */
class SidebandRegTargetReq extends Bundle {
  // From the remote and not from our own Protocol Layer
  val remote = Bool()

  val write = Bool()
  val is64 = Bool()
  val logicalOffset = UInt(24.W)
  val be = UInt(8.W)
  val wdata = UInt(64.W)
}

/** Answer from the registers of this die. */
class SidebandRegTargetResp extends Bundle {
  val rdata = UInt(64.W)
  val unsupported = Bool()
  val internalError = Bool()
}

/** Accesses of the remote and of our Protocol Layer to this die's registers. */
class SidebandRegTargetIO extends Bundle {
  val req: DecoupledIO[SidebandRegTargetReq] =
    Flipped(Decoupled(new SidebandRegTargetReq))
  val resp: DecoupledIO[SidebandRegTargetResp] =
    Decoupled(new SidebandRegTargetResp)
}
