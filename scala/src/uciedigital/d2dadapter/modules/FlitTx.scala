package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

/** Inserts the header and the CRCs into the 256B flits for RDI. A beat of FDI
  * leaves in the cycle in which it arrives. Replayed flits and NOPs go between
  * those of FDI.
  */
class FlitTx(nBytes: Int, formats: Set[Int]) extends Module {
  val beats = Flit256B.bytes / nBytes

  val io = IO(new Bundle {
    val format = Input(new FlitFormatLevels(formats))
    val retryOn = Input(Bool())

    // Gate is open. Retry can still hold back new flits.
    val open = Input(Bool())

    // RDI takes no more beats. Raw Format drops all here, a flit format only
    // the rest of an open flit.
    val sink = Input(Bool())

    // Beat may still leave
    val busy = Output(Bool())
    val retry = Flipped(new RetryFlitIO(nBytes, beats))
    val injection = new CrcInjectionFlitIO

    val fdi = new Bundle {
      val irdy = Input(Bool())
      val valid = Input(Bool())
      val data = Input(UInt((8 * nBytes).W))
      val trdy = Output(Bool())
    }
    val rdi = new Bundle {
      val irdy = Output(Bool())
      val valid = Output(Bool())
      val data = Output(UInt((8 * nBytes).W))
      val trdy = Input(Bool())
    }
  })

  val place = RegInit(0.U(log2Ceil(beats).max(1).W))
  val midFlit = place =/= 0.U
  val lastBeat = place === (beats - 1).U
  val isFlit = io.format.isFlit

  // Open flit continues to its end, and a beat on RDI stays until it is
  // taken
  val committed = RegInit(false.B)
  val pass = io.retry.run || committed
  val sinksRest = isFlit && io.sink

  // First beat selects the kind. pl_trdy may not depend on lp_valid, so it
  // only shows that payload could leave.
  val fdiOffer = io.fdi.irdy && io.fdi.valid
  val may = io.retry.may
  val picked = Wire(new FlitKind)
  picked.replay := may.replay
  picked.payload := !may.replay && may.payload && !(may.nop && !fdiOffer)
  picked.nop := !may.replay && may.nop && !(may.payload && fdiOffer)
  val kindHeld = RegEnable(picked, 0.U.asTypeOf(new FlitKind), !committed)
  val kind = Mux(committed, kindHeld, picked)
  val isOurs = kind.replay || kind.nop

  val offer = pass && Mux(isOurs, !sinksRest, kind.payload && fdiOffer)
  val taken = offer && Mux(isOurs, io.rdi.trdy, io.fdi.trdy)

  // No beat of the flit was taken, or nobody continues it
  val dropped = sinksRest && !(midFlit && offer)
  when(taken && isFlit) {
    place := (if (beats == 1) 0.U else place + 1.U)
    committed := !lastBeat
  }.elsewhen(dropped) {
    place := 0.U
    committed := false.B
  }.elsewhen(offer && isFlit) {
    committed := true.B
  }

  io.busy := RegNext(io.open || committed, false.B)

  io.retry.starts := isFlit && offer && !committed && !sinksRest
  io.retry.startKind := picked
  io.retry.underWay := committed
  io.retry.dropped := dropped
  io.retry.taken := isFlit && taken
  io.retry.kind := kind
  io.retry.place := place
  io.retry.data := io.fdi.data

  // Sink ends a flit before RDI has all of it
  val flitDone = isFlit && taken && lastBeat
  io.injection.done := flitDone && !io.sink
  io.injection.free := !(committed || isFlit && offer) || flitDone || dropped

  io.rdi.valid := pass && !sinksRest &&
    (isOurs || (kind.payload && io.fdi.valid))
  io.rdi.irdy := pass && !sinksRest && (isOurs || (kind.payload && io.fdi.irdy))
  val payloadPlace =
    Mux(committed, kindHeld.payload, may.payload && !may.replay)
  io.fdi.trdy := Mux(
    io.sink,
    !isFlit || (midFlit && kindHeld.payload),
    pass && io.rdi.trdy && payloadPlace
  )

  // Unchanged while the flit waits for RDI
  val pickedSequence = Mux(
    picked.replay,
    io.retry.forReplay,
    Mux(picked.nop, io.retry.forNop, io.retry.forPayload)
  )
  val sequence = Mux(
    committed,
    RegEnable(pickedSequence, 0.U.asTypeOf(new FlitSequence), !committed),
    pickedSequence
  )

  // NOP is all 0 except for the numbers
  val source = Mux(
    kind.replay,
    io.retry.row,
    Mux(kind.nop, 0.U, io.fdi.data)
  )

  // For each beat of the flit, the position of this byte
  private def flitBytes(i: Int): Seq[(Bool, Int)] =
    Seq.tabulate(beats)(b => ((place === b.U) -> (b * nBytes + i)))

  // `use` lists this byte for the current format
  private def isByte(i: Int)(use: Int => Seq[Int]): Bool =
    flitBytes(i)
      .map { case (here, byte) =>
        here && io.format.isAny(use(_).contains(byte))
      }
      .reduce(_ || _)

  val withHeader = Wire(Vec(nBytes, UInt(8.W)))
  for (i <- 0 until nBytes) {
    val byte = source(8 * i + 7, 8 * i)
    val header = FlitHeader.pack(byte, io.retryOn, sequence)
    val isFirst = isByte(i)(f => Seq(Flit256BLayout.headerByte(f)))
    val isSecond = isByte(i)(f => Seq(Flit256BLayout.headerByte(f) + 1))
    val isReserved = isByte(i)(Flit256BLayout.reserved)
    withHeader(i) := Mux(
      isFirst,
      header(7, 0),
      Mux(isSecond, header(15, 8), byte & Fill(8, !isReserved))
    )
  }

  val crc = Module(new Flit256BCrc(nBytes))
  crc.io.data := withHeader.asUInt
  crc.io.accept := taken
  crc.io.beat := place
  crc.io.latencyOptimized := io.format.halvesAlone

  // Row damaged in the retry buffer gets an inverted CRC, so that the remote
  // refuses it
  val rowBroken = kind.replay && io.retry.rowBad
  val broken = Wire(Vec(Flit256B.halves, Bool()))
  if (beats == 1) {
    broken.foreach(_ := rowBroken)
  } else {
    val brokenHeld = RegInit(VecInit.fill(Flit256B.halves)(false.B))
    val inSecond = place >= (beats / Flit256B.halves).U
    for (half <- 0 until Flit256B.halves) {
      broken(half) := (committed && brokenHeld(half)) ||
        (rowBroken && inSecond === (half == 1).B)
      when(taken) {
        brokenHeld(half) := broken(half)
      }.elsewhen(!committed) {
        brokenHeld(half) := false.B
      }
    }
  }

  // Each CRC leaves with the last beat that it covers, or later. CRC injection
  // changes the first one.
  val crcOfHalf = Seq(
    Mux(io.format.halvesAlone, crc.io.crc(0), crc.io.firstCrc),
    crc.io.crc(crc.halvesPerBeat - 1)
  ).zip(broken).zip(Seq(io.injection.flip, 0.U)).map {
    case ((value, wrong), flip) => value ^ (Fill(FlitCrc.width, wrong) | flip)
  }
  val out = Wire(Vec(nBytes, UInt(8.W)))
  for (i <- 0 until nBytes) {
    val choices = for {
      half <- 0 until Flit256B.halves
      b <- 0 until FlitCrc.crcBytes
    } yield isByte(i)(f => Seq(Flit256BLayout.crcBytes(f)(half) + b)) ->
      crcOfHalf(half)(8 * b + 7, 8 * b)

    // Bytes that never hold a CRC stay wires
    out(i) := choices.foldLeft(withHeader(i)) { case (rest, (here, value)) =>
      if (here.isLit && here.litValue == 0) rest else Mux(here, value, rest)
    }
  }
  io.rdi.data := out.asUInt
}
