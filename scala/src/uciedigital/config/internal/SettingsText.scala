package edu.berkeley.cs.uciedigital.config

import edu.berkeley.cs.uciedigital.common.FlitFormatNumber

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
    val formats =
      value("formats").fold(d.formats)(formatsFrom(_, interfaces.bytes))
    val retryBufferRows = int("retryBufferRows", d.retryBufferRows)
    val interrupts = bool("interrupts", d.interrupts)

    val unknown = values.keySet -- names
    require(
      unknown.isEmpty,
      s"${unknown.mkString(", ")} is no setting. The settings are " +
        names.mkString(", ")
    )
    UcieSettings(
      afe,
      interfaces,
      sideband,
      resetValues,
      formats,
      retryBufferRows,
      interrupts
    )
  }

  private def formatsFrom(text: String, bytes: Int): Set[Int] = {
    val formats: Set[Int] = text match {
      case "raw" => Set.empty
      case "all" =>
        val fit = FlitFormatNumber.allFor(bytes)
        require(fit.nonEmpty, s"No flit format fits words of $bytes bytes")
        fit
      case numbers if numbers.matches("[2-6](\\+[2-6])*") =>
        numbers.split("\\+").map(_.toInt).toSet
      case other =>
        sys.error(
          "formats must be all, raw or numbers from 2 to 6 as in 3+4, got " +
            other
        )
    }
    if (formats.nonEmpty)
      println(
        "Flit formats built beside Raw Format: " +
          formats.toSeq.sorted.mkString(", ")
      )
    formats
  }
}
