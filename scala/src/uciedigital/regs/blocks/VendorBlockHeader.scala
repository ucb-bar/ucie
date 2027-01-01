package edu.berkeley.cs.uciedigital.regs

import chisel3._
import freechips.rocketchip.regmapper.RegField

/** The four words at the start of each vendor block, and the checks for added
  * registers. The build fails if one overlaps a register of the block or lies
  * outside the block.
  */
object VendorBlockHeader {
  // `vendorId` is the value that software set, `builtId` its reset value
  def rows(
      f: RegFieldTypes,
      vendorId: UInt,
      builtId: BigInt,
      blockId: BigInt,
      blockLength: BigInt,
      blockName: String
  ): Seq[(Int, Seq[RegField])] = Seq(
    0x0 -> Seq(
      f.RO(
        16,
        vendorId,
        "vendor_id",
        "Vendor ID (implementation-specific block)",
        reset = Some(builtId)
      ),
      f.HWInit(
        16,
        blockId,
        "vendor_id_reg_block",
        s"Vendor ID Register Block $blockName"
      )
    ),
    0x4 -> Seq(
      f.HWInit(
        4,
        0x0,
        "vendor_reg_block_version",
        "Vendor Register Block Version"
      ),
      f.RsvdP(28, "vendor_reg_block_rsvd_63_36")
    ),
    0x8 -> Seq(
      f.HWInit(
        32,
        blockLength,
        "vendor_reg_block_length",
        "Vendor Register Block Length"
      )
    ),
    0xc -> Seq(f.RsvdP(32, "vendor_reg_block_rsvd_127_96"))
  )

  // Added register has to lie behind the built-in ones and within the block,
  // aligned to 4 bytes, without overlaps
  def requireCustomRegs(
      label: String,
      offsets: Seq[Int],
      firstCustom: Int,
      blockLength: BigInt,
      occupied: Set[Int]
  ): Unit = {
    offsets.foreach { off =>
      require(
        off >= firstCustom,
        s"$label customReg offset 0x${off.toHexString} must be >= " +
          s"0x${firstCustom.toHexString} (past the built-in registers)"
      )
      require(
        off % 4 == 0,
        s"$label customReg offset 0x${off.toHexString} must be 4-byte aligned"
      )
      require(
        BigInt(off) < blockLength,
        s"$label customReg offset 0x${off.toHexString} must be < block " +
          s"length 0x${blockLength.toString(16)}"
      )
      require(
        !occupied.contains(off),
        s"$label customReg offset 0x${off.toHexString} collides with a " +
          "built-in register"
      )
    }
    require(
      offsets.distinct.size == offsets.size,
      s"$label customReg offsets must be distinct, got " +
        s"${offsets.map(_.toHexString)}"
    )
  }
}
