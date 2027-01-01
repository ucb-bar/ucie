package edu.berkeley.cs.uciedigital.regs

import chisel3._
import freechips.rocketchip.regmapper.RegField

/** Offsets of the Adapter's vendor registers in their block. */
object D2dVendorOffsets {
  val ProtoCtrl = 0x10
  val PlErrorStatus = 0x14
  val PlErrorMask = 0x18
  val LinkParityStatus = 0x1c
}

/** Adapter's vendor registers. They request LinkReset, Disabled or LinkError,
  * for which the spec has no register, and log received words with pl_error. A
  * request holds until software clears its bit, and the Link stays down until
  * then.
  */
class D2dVendorRegBlock(
    f: RegFieldTypes,
    params: UcieRegParams,
    vendorId: UInt,
    vIn: D2dToVendor,
    vOut: VendorToD2d
) {
  import D2dVendorOffsets._
  val BlockId = 0x2
  val blockLength: BigInt = UcieRegMap.VendorBlockSize
  val FirstCustom = 0x10

  val protoLinkReset = f.RW(
    1,
    0,
    "proto_link_reset",
    "Protocol Layer LinkReset request, held while set"
  )
  val protoDisable = f.RW(
    1,
    0,
    "proto_disable",
    "Protocol Layer Disable request, held while set"
  )
  val protoLinkError = f.RW(
    1,
    0,
    "proto_link_error",
    "Protocol Layer lp_linkerror, held while set"
  )
  vOut.protoLinkReset := protoLinkReset.reg.asBool
  vOut.protoDisable := protoDisable.reg.asBool
  vOut.protoLinkError := protoLinkError.reg.asBool

  // Masks only the interrupt below, not the status
  val plErrorStatus = f.RW1CS(
    1,
    vIn.plErrorReceived.asUInt,
    "pl_error_received",
    "Protocol Layer pl_error received"
  )
  val plErrorMask = f.RWS(
    1,
    1,
    "pl_error_received_mask",
    "Protocol Layer pl_error received Mask"
  )

  // Raw Format has no retry, so software has to know about a lost word
  val plErrorIrq: Bool = plErrorStatus.reg.asBool && !plErrorMask.reg.asBool

  def customRegs: Seq[(Int, Seq[RegField])] = Seq(
    ProtoCtrl -> Seq(
      protoLinkReset.field,
      protoDisable.field,
      protoLinkError.field,
      f.RsvdP(29, "proto_ctrl_rsvd_31_3")
    ),
    PlErrorStatus -> Seq(
      plErrorStatus.field,
      f.RsvdZ(31, "pl_error_status_rsvd_31_1")
    ),
    PlErrorMask -> Seq(
      plErrorMask.field,
      f.RsvdP(31, "pl_error_mask_rsvd_31_1")
    )
  ) ++ parityStatus

  // Only with a flit format. Shows if parity runs in neither direction, as the
  // Number of 64 Byte Inserts is less than one RDI word.
  def parityStatus: Seq[(Int, Seq[RegField])] =
    vIn.parityTxRuns.zip(vIn.parityRxRuns).toSeq.map { case (tx, rx) =>
      LinkParityStatus -> Seq(
        f.RO(
          1,
          tx.asUInt,
          "link_parity_tx_runs",
          "Remote takes our parity bytes, agreed in the last Retrain"
        ),
        f.RO(
          1,
          rx.asUInt,
          "link_parity_rx_runs",
          "Remote's parity bytes are checked, agreed in the last Retrain"
        ),
        f.RsvdZ(30, "link_parity_status_rsvd_31_2")
      )
    }

  val headerRows: Seq[(Int, Seq[RegField])] =
    VendorBlockHeader.rows(
      f,
      vendorId,
      params.vendorId,
      BlockId,
      blockLength,
      "D2D"
    )

  def entries(base: BigInt): Seq[RegField.Map] = {
    val occupied = headerRows.map(_._1).toSet
    VendorBlockHeader.requireCustomRegs(
      "D2D vendor",
      customRegs.map(_._1),
      FirstCustom,
      blockLength,
      occupied
    )

    (headerRows ++ customRegs).map { case (off, fields) =>
      (base + off).toInt -> fields
    }
  }
}
