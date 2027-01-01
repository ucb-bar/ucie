package edu.berkeley.cs.uciedigital.config

/** Reads settings from text such as UCIE_SETTINGS="serRatio=64 bytes=128".
  *
  * docs/configuration.md describes the format.
  */
object SettingsText {
  def parse(text: String): UcieSettings = {
    val values = text
      .split("[ ,]+")
      .filter(_.nonEmpty)
      .map { entry =>
        entry.split("=") match {
          case Array("rxWords", value) => "rxWordsInPhy" -> value
          case Array(name, value)      => name -> value
          case _ => sys.error(s"$entry is no setting, write name=value")
        }
      }
      .toMap

    // Collects all names looked up, as the list of valid names
    val names = scala.collection.mutable.LinkedHashSet[String]()
    def value(name: String): Option[String] = {
      names += name
      values.get(name)
    }
    def int(name: String, default: Int) =
      value(name).fold(default)(_.toInt)
    def bool(name: String, default: Boolean) =
      value(name).fold(default)(_.toBoolean)

    // Preset or the defaults give the rest
    val d = value("preset").fold(UcieSettings()) { name =>
      val presets = UcieSettings.presets
      presets.getOrElse(
        name,
        sys.error(
          s"$name is no preset. The presets are ${presets.keys.mkString(", ")}"
        )
      )
    }
    val afe = AfeSettings(
      serRatio = int("serRatio", d.afe.serRatio),
      lanes = int("lanes", d.afe.lanes),
      separateDivClocks = bool("separateDivClocks", d.afe.separateDivClocks)
    )
    val interfaces = InterfaceSettings(
      bytes = int("bytes", d.interfaces.bytes),
      ncWidth = int("ncWidth", d.interfaces.ncWidth)
    )
    val sb = d.sideband
    val sideband = SidebandSettings(
      sbCredits = int("sbCredits", sb.sbCredits),
      msgQueueDepth = int("msgQueueDepth", sb.msgQueueDepth),
      completionQueueDepth =
        int("completionQueueDepth", sb.completionQueueDepth),
      regRequestQueueDepth =
        int("regRequestQueueDepth", sb.regRequestQueueDepth),
      otherQueueDepth = int("otherQueueDepth", sb.otherQueueDepth)
    )
    val r = d.resetValues
    val resetValues = RegisterResets(
      maxLinkSpeedGTs = int("maxLinkSpeedGTs", r.maxLinkSpeedGTs),
      terminatedAtRate = value("terminatedAtRate")
        .fold(r.terminatedAtRate)(_.split(":").map(_.toInt).toSet),
      txEqSupport = bool("txEqSupport", r.txEqSupport),
      txVswingCode = int("txVswingCode", r.txVswingCode),
      rxClockModeSupport = int("rxClockModeSupport", r.rxClockModeSupport),
      rxClockPhaseSupport = int("rxClockPhaseSupport", r.rxClockPhaseSupport),
      txWordsInPhy = int("txWordsInPhy", r.txWordsInPhy),
      rxWordsInPhy = int("rxWordsInPhy", r.rxWordsInPhy)
    )
    val interrupts = bool("interrupts", d.interrupts)

    val unknown = values.keySet -- names
    require(
      unknown.isEmpty,
      s"${unknown.mkString(", ")} is no setting. The settings are " +
        names.mkString(", ")
    )
    UcieSettings(afe, interfaces, sideband, resetValues, interrupts)
  }
}
