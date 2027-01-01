package edu.berkeley.cs.uciedigital.regs

import chisel3._
import freechips.rocketchip.regmapper.{
  RegField,
  RegFieldAccessType,
  RegFieldDesc,
  RegFieldWrType,
  RegReadFn,
  RegWriteFn
}

/** Field of the register map with its value for the hardware. */
final case class UcieRegField(field: RegField, reg: UInt) {
  // Only this die may write, including its Protocol Layer. A write of the
  // remote completes without an effect, as on a read only field.
  def localOnly: UcieRegField = copy(field =
    field.copy(desc =
      field.desc.map(_.copy(group = Some(RegFieldTypes.LocalWrite)))
    )
  )
}

/** Status field. `left` is the status after software's clear in this clock. A
  * log has to treat an error in the same clock as a new one.
  */
final case class UcieStatusField(field: RegField, reg: UInt, left: UInt)

/** Bit that software sets and hardware clears. `fire` is a pulse when it is
  * set, and `pending` is high until it is cleared.
  */
final case class UcieAutoClear(field: RegField, fire: Bool, pending: Bool)

/** Groups of fields that the register mapper treats specially. */
object RegFieldTypes {
  // Remote can read but not write these
  val LocalWrite = "local_write"
}

/** Resets of the sticky and of the other fields. */
object UcieResets {
  def apply(implicitReset: Reset, linkReset: Bool): (Bool, Bool) = {
    val sticky = implicitReset.asBool
    val nonSticky = sticky || linkReset
    (sticky, nonSticky)
  }
}

/** Register attributes of the spec, as builders for the fields of the register
  * map.
  *
  *   - Sticky fields keep their value through a link reset, all others don't.
  *   - Status bit that hardware sets in the clock of software's clear stays
  *     set.
  *   - Fields that are local to this die ignore writes of the remote.
  *
  * If the chip gives the registers their own reset, they keep their values
  * while the controller is reset. `controllerUp` is low then, so that no bit
  * waits forever for a controller that has lost the request.
  */
class RegFieldTypes(
    val stickyReset: Bool,
    val nonStickyReset: Bool,
    val controllerUp: Bool
) {
  import RegFieldAccessType.{R, RW => RWacc}

  // RegFieldDesc has no flag for sticky fields, so their description gets this
  // text
  val StickyNote = " [sticky: survives a link reset]"

  def desc(
      name: String,
      description: String,
      access: RegFieldAccessType.RegFieldAccessType,
      reset: Option[BigInt] = None,
      wrType: Option[RegFieldWrType.RegFieldWrType] = None,
      volatile: Boolean = false
  ): RegFieldDesc =
    RegFieldDesc(
      name = name,
      desc = description,
      access = access,
      wrType = wrType,
      reset = reset,
      volatile = volatile
    )

  def stickyReg(width: Int, init: BigInt): UInt =
    withReset(stickyReset)(RegInit(init.U(width.W)))
  def nonStickyReg(width: Int, init: BigInt): UInt =
    withReset(nonStickyReset)(RegInit(init.U(width.W)))

  def RO(
      width: Int,
      value: UInt,
      name: String,
      description: String,
      reset: Option[BigInt] = None
  ): RegField = RegField.r(
    width,
    value,
    desc(name, description, R, reset = reset, volatile = true)
  )

  def HWInit(
      width: Int,
      value: BigInt,
      name: String,
      description: String
  ): RegField =
    RegField.r(
      width,
      value.U(width.W),
      desc(name, description, R, reset = Some(value))
    )

  def RsvdP(width: Int, name: String = "rsvdp"): RegField =
    RegField.r(
      width,
      0.U(width.W),
      desc(name, "Reserved and Preserved (RsvdP)", R, Some(0))
    )
  def RsvdZ(width: Int, name: String = "rsvdz"): RegField =
    RegField.r(
      width,
      0.U(width.W),
      desc(name, "Reserved and Zero (RsvdZ)", R, Some(0))
    )

  // ===========================================================================
  // Read-write
  // ===========================================================================
  def RW(
      width: Int,
      init: BigInt,
      name: String,
      description: String
  ): UcieRegField = {
    val reg = nonStickyReg(width, init)
    UcieRegField(
      RegField(width, reg, desc(name, description, RWacc, Some(init))),
      reg
    )
  }

  def RWS(
      width: Int,
      init: BigInt,
      name: String,
      description: String
  ): UcieRegField = {
    val reg = stickyReg(width, init)
    UcieRegField(
      RegField(
        width,
        reg,
        desc(name, description + StickyNote, RWacc, Some(init))
      ),
      reg
    )
  }

  def RWSLocal(
      width: Int,
      init: BigInt,
      name: String,
      description: String
  ): UcieRegField = RWS(width, init, name, description).localOnly

  // For a capability that firmware lowers to match the package. A reserved
  // code, or more than the hardware can do, is ignored.
  def RWSUpTo(
      width: Int,
      init: BigInt,
      max: BigInt,
      name: String,
      description: String
  ): UcieRegField = {
    require(init <= max, s"$name resets above its highest value")
    capability(width, init, _ <= max.U, name, description)
  }

  // For codes that don't increase with their meaning
  def RWSOneOf(
      width: Int,
      init: BigInt,
      codes: Seq[BigInt],
      name: String,
      description: String
  ): UcieRegField = {
    require(codes.contains(init), s"$name resets to a value it can't take")
    capability(
      width,
      init,
      data => codes.map(data === _.U).reduce(_ || _),
      name,
      description
    )
  }

  private def capability(
      width: Int,
      init: BigInt,
      takes: UInt => Bool,
      name: String,
      description: String
  ): UcieRegField = {
    val reg = stickyReg(width, init)
    val write = RegWriteFn { (valid, data) =>
      when(valid && takes(data))(reg := data)
      true.B
    }
    val d = desc(name, description + StickyNote, RWacc, Some(init))
    UcieRegField(RegField(width, reg, write, Some(d)), reg)
  }

  // Follows another field, which firmware can change, until software writes it
  def RWFollowing(
      other: UInt,
      init: BigInt,
      name: String,
      description: String
  ): UcieRegField = {
    val width = other.getWidth
    val reg = nonStickyReg(width, init)
    val written = nonStickyReg(1, 0)
    val value = Mux(written.asBool, reg, other)
    val write = RegWriteFn { (valid, data) =>
      when(valid) {
        reg := data
        written := 1.U
      }
      true.B
    }
    val d = desc(name, description, RWacc, Some(init), volatile = true)
    UcieRegField(RegField(width, RegReadFn(value), write, Some(d)), value)
  }

  // Choice that the part may not have. While held it reads 1, whatever
  // software wrote. `init` is only for the description, and is the value in
  // this build.
  def RWHeldHigh(
      held: Bool,
      init: BigInt,
      name: String,
      description: String
  ): UcieRegField = {
    val reg = nonStickyReg(1, 0)
    val value = (reg.asBool || held).asUInt
    val d = desc(name, description, RWacc, Some(init), volatile = true)
    val write = RegWriteFn { (valid, data) =>
      when(valid) { reg := data }
      true.B
    }
    UcieRegField(RegField(1, RegReadFn(value), write, Some(d)), value)
  }

  // ===========================================================================
  // Status and requests
  // ===========================================================================
  def ROS(
      width: Int,
      init: BigInt,
      name: String,
      description: String
  ): UcieRegField = {
    val reg = stickyReg(width, init)
    UcieRegField(
      RegField
        .r(width, reg, desc(name, description, R, Some(init), volatile = true)),
      reg
    )
  }

  def RW1C(
      width: Int,
      hwSet: UInt,
      name: String,
      description: String
  ): UcieRegField = {
    val reg = nonStickyReg(width, 0)
    val d = desc(
      name,
      description,
      RWacc,
      Some(0),
      Some(RegFieldWrType.ONE_TO_CLEAR),
      volatile = true
    )
    UcieRegField(RegField.w1ToClear(width, reg, hwSet, Some(d)), reg)
  }

  def RW1CS(
      width: Int,
      hwSet: UInt,
      name: String,
      description: String
  ): UcieStatusField = {
    val reg = stickyReg(width, 0)
    val left = WireDefault(reg)
    val write = RegWriteFn { (valid, data) =>
      when(valid)(left := reg & ~data)
      true.B
    }
    reg := left | hwSet
    val d = desc(
      name,
      description,
      RWacc,
      Some(0),
      Some(RegFieldWrType.ONE_TO_CLEAR),
      volatile = true
    )
    UcieStatusField(RegField(width, RegReadFn(reg), write, d), reg, left)
  }

  // W1S bit held until it is taken. Set has priority, so a write in that
  // cycle is a new request.
  def W1SPending(
      hwDone: Bool,
      name: String,
      description: String
  ): UcieAutoClear = {
    val pending = nonStickyReg(1, 0)
    val fire = WireDefault(false.B)
    val write = RegWriteFn { (valid, data) =>
      when(valid && data(0))(fire := true.B)
      true.B
    }

    // Mapper shows each write for one cycle, so every cycle is a new write
    when(fire)(pending := 1.U).elsewhen(hwDone)(pending := 0.U)
    val d = desc(name, description, RWacc, Some(0), volatile = true)
    UcieAutoClear(RegField(1, pending, write, Some(d)), fire, pending(0))
  }

  def RWautoClear(
      hwDone: Bool,
      ignoreWhen: Bool,
      name: String,
      description: String
  ): UcieAutoClear = {
    val pending = nonStickyReg(1, 0)
    val fire = WireDefault(false.B)
    val write = RegWriteFn { (valid, data) =>
      when(valid && data(0) && !ignoreWhen && !pending(0)) {
        pending := 1.U
        fire := true.B
      }
      when(hwDone)(pending := 0.U)
      true.B
    }
    val d = desc(name, description, RWacc, Some(0), volatile = true)
    UcieAutoClear(RegField(1, pending, write, Some(d)), fire, pending(0))
  }

  def paddedRow(
      offset: Int,
      field: RegField,
      usedBits: Int,
      reservedTail: Int => RegField
  ): RegField.Map =
    if (usedBits >= 32) offset -> Seq(field)
    else offset -> Seq(field, reservedTail(32 - usedBits))

  def rows64(offset: Int, lo: RegField, hi: RegField): Seq[RegField.Map] =
    Seq(offset -> Seq(lo), (offset + 4) -> Seq(hi))
}
