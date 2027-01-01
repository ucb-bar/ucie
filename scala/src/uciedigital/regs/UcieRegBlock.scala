package edu.berkeley.cs.uciedigital.regs

import chisel3._
import freechips.rocketchip.diplomacy.SimpleDevice
import freechips.rocketchip.regmapper.RegField
import freechips.rocketchip.resources.{
  Description,
  ResourceBindings,
  ResourceString
}

/** Signals between the registers and the layers. */
class UcieRegBlockIO(params: UcieRegParams) extends Bundle {
  val linkReset = Input(Bool())

  // Low while the controller is in reset. The registers keep their values then,
  // so a bit that waits for the controller has to be cleared.
  val controllerUp = Input(Bool())

  val adapterToRegs = Input(new AdapterToRegs(params.flits))
  val regsToAdapter = Output(new RegsToAdapter(params.flits))
  val phyToRegs = Input(new PhyToRegs(params.numModules))
  val regsToPhy = Output(new RegsToPhy(params.numModules))
  val linkToRegs = Input(new LinkToRegs)
  val regsToLink = Output(new RegsToLink(params.flits))
  val mailboxSideband = new MailboxToSideband
  val sidebandRegTarget = new SidebandRegTargetIO

  val vendorToPhy =
    if (params.hasVendorPhyBlock)
      Some(Output(new VendorToPhy(params.slots, params.flits)))
    else None
  val phyToVendor =
    if (params.hasVendorPhyBlock)
      Some(Input(new PhyToVendor(params.slots)))
    else None
  val vendorToD2d =
    if (params.hasVendorD2dBlock) Some(Output(new VendorToD2d)) else None
  val d2dToVendor =
    if (params.hasVendorD2dBlock) Some(Input(new D2dToVendor(params.flits)))
    else None
}

/** The four interrupts, by name so that a new one doesn't change modules that
  * don't use it.
  */
final case class UcieIrqs(
    linkEvent: Bool,
    linkError: Bool,
    training: Bool,
    plError: Bool
) {
  def toSeq: Seq[Bool] = Seq(linkEvent, linkError, training, plError)
}

/** Names of the four interrupts. */
object UcieIrqs {
  // As in the device tree, in the order of `toSeq`
  val names = Seq("link-event", "link-error", "training", "pl-error")
  val count = names.size
}

/** Device tree entry of the registers. Software finds an interrupt by its name,
  * not its position.
  */
class UcieRegDevice(devname: String, compatible: String, interrupts: Boolean)
    extends SimpleDevice(devname, Seq(compatible)) {
  override def describe(resources: ResourceBindings): Description = {
    val Description(name, mapping) = super.describe(resources)
    val names = Option.when(interrupts)(
      "interrupt-names" -> UcieIrqs.names.map(ResourceString(_))
    )
    Description(name, mapping ++ names)
  }
}

/** Register block with its ports, its register map and its interrupts.
  *
  * `build` creates the whole map, which the chip's bus and the remote both
  * access. An interrupt is a level that stays high until software has handled
  * its cause.
  *
  * Registers may keep running while the controller is reset, with
  * `controllerUp` low. They may not be reset alone, or the status shows a
  * change of the Link that never happened.
  */
object UcieRegBlock {
  def build(
      io: UcieRegBlockIO,
      implicitReset: Reset,
      params: UcieRegParams,
      base: BigInt = 0
  ): (Seq[RegField.Map], UcieIrqs) = {
    val alloc = params.allocation
    val (stickyReset, nonStickyReset) = UcieResets(implicitReset, io.linkReset)
    val f = new RegFieldTypes(stickyReset, nonStickyReset, io.controllerUp)

    val dvsec = new UcieLinkDvsecRegs(
      f,
      io.linkToRegs,
      io.regsToLink,
      io.mailboxSideband,
      params
    )
    val adapterMerged = Wire(new AdapterToRegs(params.flits))
    adapterMerged := io.adapterToRegs
    when(dvsec.mailboxHeaderLog1.valid) {
      adapterMerged.headerLog1.valid := true.B
      adapterMerged.headerLog1.bits := dvsec.mailboxHeaderLog1.bits
    }
    adapterMerged.headerLog1Rearm := dvsec.mailboxHeaderLog1Rearm

    // Without a vendor block the capability is that of the build settings
    val partCapability = Wire(new PhyCapabilityFields)
    partCapability := PhyCapabilityFields.fromParams(params.phyCapability)
    val block =
      new D2DPhyRegisterBlock(
        f,
        adapterMerged,
        io.regsToAdapter,
        io.phyToRegs,
        io.regsToPhy,
        partCapability,
        params
      )

    // Named, as its interrupt is used below
    val phyVendor: Option[(PhyVendorRegBlock, BigInt)] =
      alloc.phyVendorBase.map { b =>
        (
          new PhyVendorRegBlock(
            f,
            params,
            io.phyToVendor.get,
            io.vendorToPhy.get
          ),
          b
        )
      }

    phyVendor.foreach { case (v, _) => partCapability := v.partCapability }

    val d2dVendor: Option[(D2dVendorRegBlock, BigInt)] =
      alloc.d2dVendorBase.map { b =>
        (
          new D2dVendorRegBlock(
            f,
            params,
            phyVendor.map(_._1.vendorId).getOrElse(params.vendorId.U(16.W)),
            io.d2dToVendor.get,
            io.vendorToD2d.get
          ),
          b
        )
      }

    val vendorEntries: Seq[RegField.Map] =
      phyVendor.toSeq.flatMap { case (v, b) => v.entries(base + b) } ++
        d2dVendor.toSeq.flatMap { case (v, b) => v.entries(base + b) }

    val entries: Seq[RegField.Map] =
      dvsec.entries(base + alloc.dvsecBase) ++ block.entries(
        base + alloc.d2dPhyBase
      ) ++ vendorEntries

    (
      entries,
      UcieIrqs(
        linkEvent = dvsec.linkEventIrq,
        linkError = dvsec.linkErrorIrq,
        training = phyVendor.map(_._1.trainingIrq).getOrElse(false.B),
        plError = d2dVendor.map(_._1.plErrorIrq).getOrElse(false.B)
      )
    )
  }
}
