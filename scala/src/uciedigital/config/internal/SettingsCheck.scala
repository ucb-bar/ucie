package edu.berkeley.cs.uciedigital.config

import chisel3.util.isPow2

/** Stops a build whose settings can't work. */
private[config] object SettingsCheck {
  def apply(settings: UcieSettings): Unit = {
    import settings._

    require(
      afe.serRatio >= 8 && isPow2(afe.serRatio),
      s"serRatio must be a power of two, 8 or more, got ${afe.serRatio}"
    )
    oneOf("lanes", afe.lanes, 8, 16)
    oneOf("bytes", interfaces.bytes, 64, 128, 256, 512)
    oneOf("ncWidth", interfaces.ncWidth, 8, 16, 32)
    require(
      interfaces.bytes * 8 >= afe.lanes * afe.serRatio,
      s"bytes must hold a word of all Lanes, " +
        s"${afe.lanes * afe.serRatio / 8} or more, got ${interfaces.bytes}"
    )

    // Remote's four register requests each hold a credit until they are
    // served, and messages need more
    import sideband._
    require(
      sbCredits >= 5 && sbCredits <= 32,
      s"sbCredits must be 5 to 32, got $sbCredits"
    )
    require(
      Seq(msgQueueDepth, regRequestQueueDepth, otherQueueDepth)
        .forall(_ >= sbCredits),
      s"msgQueueDepth, regRequestQueueDepth and otherQueueDepth must be " +
        s"sbCredits ($sbCredits) or more, got $msgQueueDepth, " +
        s"$regRequestQueueDepth and $otherQueueDepth"
    )
    require(
      completionQueueDepth >= 32,
      s"completionQueueDepth must be 32 or more, got $completionQueueDepth"
    )

    import resetValues._
    oneOf("maxLinkSpeedGTs", maxLinkSpeedGTs, 4, 8, 12, 16, 24, 32)
    require(
      txEqSupport || maxLinkSpeedGTs <= 16,
      s"maxLinkSpeedGTs must be 16 or less without txEqSupport, " +
        s"got $maxLinkSpeedGTs"
    )

    flits.validateFor(interfaces.bytes)
  }

  private def oneOf(name: String, value: Int, allowed: Int*): Unit =
    require(
      allowed.contains(value),
      s"$name must be ${allowed.init.mkString(", ")} or ${allowed.last}, " +
        s"got $value"
    )
}
