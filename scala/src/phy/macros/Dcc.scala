package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._
import chisel3.experimental.BundleLiterals._

/** The duty-cycle corrector (`dcc`) inside every TX and RX lane tile, and the
  * logic that drives it.
  *
  * The cell has an actuator, two banks of switches that move the clock's duty
  * cycle, and a sensing path: a filter on the corrected clock, a 7-bit RDAC for
  * a reference, and a clocked comparator between the two.
  */
object Dcc {

  /** Switches in the actuator's pull-up bank (`en_p_b`). */
  val PullUpSwitches = 79

  /** Switches in the actuator's pull-down bank (`en_n`). */
  val PullDownSwitches = 83

  /** Signed actuator code. A positive code turns that many pull-down switches
    * off, which raises the duty cycle; a negative one turns pull-up switches
    * off, which lowers it. 0 leaves every switch on.
    */
  val CodeMin = -PullUpSwitches
  val CodeMax = PullDownSwitches
  val CodeWidth = 8

  val RdacWidth = 7
  val RdacMax = (1 << RdacWidth) - 1

  /** The RDAC code for half the supply, so a 50% duty cycle. */
  val RdacMid = 63

  /** Load band for the clock frequency: 0 16 GHz, 1 12 GHz, 2 or 3 8 GHz. */
  val BandWidth = 2

  /** The actuator's pins for a code and band: `en_n`, `en_p_b` and `cap_sel`,
    * as the cell's decoder builds them.
    */
  def decode(code: SInt, band: UInt): (UInt, UInt, UInt) = {
    val lower = code < 0.S
    val mag = Mux(lower, (-code).asUInt, code.asUInt)
    val enPB =
      VecInit((0 until PullUpSwitches).map(i => lower && mag > i.U)).asUInt
    val enN = VecInit(
      (0 until PullDownSwitches).map(i => !(!lower && mag > i.U))
    ).asUInt
    (enN, enPB, Cat(band(1), band.orR))
  }
}

/** One lane's DCC control, as the controller or the registers drive it. The
  * lane decodes `code` and `band` into the actuator's switch enables and makes
  * the complements the cell also takes.
  */
class DccPinsIO extends Bundle {

  /** Actuator code, `Dcc.CodeMin` to `Dcc.CodeMax`. */
  val code = SInt(Dcc.CodeWidth.W)

  /** Load band, `Dcc.BandWidth` bits. Change it only with the lane's clock
    * gated.
    */
  val band = UInt(Dcc.BandWidth.W)

  /** RDAC code for the comparator's reference. */
  val rdac = UInt(Dcc.RdacWidth.W)

  /** Swaps the comparator's inputs. */
  val swap = Bool()

  /** Connects the sense filter. Low, the filter holds its last value. */
  val senseEn = Bool()

  /** The comparator decides on its rising edge. */
  val cmpClk = Bool()
}

object DccPinsIO {

  /** Every switch on, sensing off, the RDAC at mid-scale, 16 GHz band. */
  def idle: DccPinsIO = (new DccPinsIO).Lit(
    _.code -> 0.S(Dcc.CodeWidth.W),
    _.band -> 0.U,
    _.rdac -> Dcc.RdacMid.U,
    _.swap -> false.B,
    _.senseEn -> false.B,
    _.cmpClk -> false.B
  )
}

/** Every pin of one lane's corrector, as the cell names them, but the `_b`
  * complements: the tile wrappers drive each from its pair, since nothing needs
  * a pair apart.
  */
class DccRawPinsIO extends Bundle {
  val en_n = UInt(Dcc.PullDownSwitches.W)
  val en_p_b = UInt(Dcc.PullUpSwitches.W)
  val cap_sel = UInt(2.W)
  val sense_en = Bool()
  val rdac_code = UInt(Dcc.RdacWidth.W)
  val cmp_swap = Bool()
  val cmp_clk = Bool()
}

object DccRawPinsIO {

  /** The pins `DccPinsIO.idle` decodes to: every switch on, sensing off, the
    * RDAC at mid-scale, the 8 GHz band.
    */
  def idle: DccRawPinsIO = (new DccRawPinsIO).Lit(
    _.en_n -> ((BigInt(1) << Dcc.PullDownSwitches) - 1).U,
    _.en_p_b -> 0.U,
    _.cap_sel -> 3.U,
    _.sense_en -> false.B,
    _.rdac_code -> Dcc.RdacMid.U,
    _.cmp_swap -> false.B,
    _.cmp_clk -> false.B
  )

  /** The pins for a code, band and sensing state: what the controller and the
    * per-lane registers drive unless the lane's raw override is on.
    */
  def apply(p: DccPinsIO): DccRawPinsIO = {
    val (enN, enPB, capSel) = Dcc.decode(p.code, p.band)
    val w = Wire(new DccRawPinsIO)
    w.en_n := enN
    w.en_p_b := enPB
    w.cap_sel := capSel
    w.sense_en := p.senseEn
    w.rdac_code := p.rdac
    w.cmp_swap := p.swap
    w.cmp_clk := p.cmpClk
    w
  }
}

/** A raw override: with `sel`, a macro's pins come from `pins` as written,
  * bypassing the digital's decoding.
  */
class RawOverride[T <: Data](gen: => T) extends Bundle {
  val sel = Bool()
  val pins = gen
}

object RawOverride {

  /** Off: the decoded pins drive the macro. */
  def off[T <: Data](gen: => T): RawOverride[T] = {
    val w = Wire(new RawOverride(gen))
    w.sel := false.B
    w.pins := DontCare
    w
  }
}

/** What the controller does. */
object DccMode {
  val Width = 2

  /** Open loop: each lane's DCC pins come straight from its registers. */
  val OpenLoop = 0

  /** Calibrate the selected lanes once, then hold their codes. */
  val Once = 1

  /** Calibrate the selected lanes, then keep re-calibrating them in turn. */
  val Continuous = 2
}

/** The calibration's search. Counts are in comparator periods.
  */
class DccSearchParams extends Bundle {

  /** Actuator code a full calibration starts from. */
  val startCode = SInt(Dcc.CodeWidth.W)

  /** RDAC code the two comparator offset searches centre on: 63, half the
    * supply, calibrates to a 50% duty cycle.
    */
  val target = UInt(Dcc.RdacWidth.W)

  /** Coarse step of the actuator's code. */
  val coarse = UInt(4.W)

  /** Periods between coarse steps. */
  val coarseEvery = UInt(6.W)

  /** Periods between fine steps. */
  val fineEvery = UInt(6.W)

  /** Most fine steps a search takes before it averages. */
  val settleMax = UInt(6.W)

  /** Log2 of the fine steps each search averages over (4: 16 steps). */
  val avgLog2 = UInt(3.W)

  /** Periods the filter settles for after it connects, before any decision
    * counts.
    */
  val settle = UInt(6.W)
}

/** The calibration's timing, in PHY test clock cycles. */
class DccTimingParams extends Bundle {

  /** PHY test clock cycles `cmp_clk` stays high, and then low. Below 3 counts
    * as 3: a decision crosses back through a two-flop synchronizer before the
    * comparator's next edge.
    */
  val halfPeriod = UInt(4.W)

  /** PHY test clock cycles without a transition of a direction's divided clock
    * after which that direction's clock counts as stopped.
    */
  val activityWindow = UInt(8.W)

  /** In continuous mode, PHY test clock cycles between one lane's
    * re-calibration and the next lane's.
    */
  val trackInterval = UInt(16.W)
}

/** Both, each one register. */
class DccCalParams extends Bundle {
  val search = new DccSearchParams
  val timing = new DccTimingParams
}

object DccCalParams {
  def default: DccCalParams = (new DccCalParams).Lit(
    _.search.startCode -> 0.S(Dcc.CodeWidth.W),
    _.search.target -> Dcc.RdacMid.U,
    _.search.coarse -> 8.U,
    _.search.coarseEvery -> 16.U,
    _.search.fineEvery -> 8.U,
    _.search.settleMax -> 16.U,
    _.search.avgLog2 -> 4.U,
    _.search.settle -> 16.U,
    _.timing.halfPeriod -> 4.U,
    _.timing.activityWindow -> 64.U,
    _.timing.trackInterval -> 1024.U
  )
}

class DccControllerIO(numLanes: Int, numGroups: Int) extends Bundle {
  val mode = Input(UInt(DccMode.Width.W))

  /** Starts a calibration of every lane in `laneMask`, in `Once` or
    * `Continuous` mode. Ignored while one is running.
    */
  val start = Input(Bool())
  val laneMask = Input(UInt(numLanes.W))
  val params = Input(new DccCalParams)

  /** Load band for every lane the controller drives. */
  val band = Input(UInt(Dcc.BandWidth.W))

  /** Each lane's pins in open-loop mode. */
  val openLoop = Input(Vec(numLanes, new DccPinsIO))

  /** Each lane's `cmp_q`, straight from the cell: asynchronous. */
  val cmpQ = Input(Vec(numLanes, Bool()))

  /** A flop toggling on each clock group's divided clock, asynchronous: it
    * stops when that group's lane clocks are gated.
    */
  val groupToggle = Input(Vec(numGroups, Bool()))

  val pins = Output(Vec(numLanes, new DccPinsIO))
  val cmpQSync = Output(Vec(numLanes, Bool()))
  val groupActive = Output(Vec(numGroups, Bool()))
  val resultCode = Output(Vec(numLanes, SInt(Dcc.CodeWidth.W)))
  val resultRdac = Output(Vec(numLanes, UInt(Dcc.RdacWidth.W)))

  /** Lanes with a completed calibration since the last `start`. */
  val calibrated = Output(UInt(numLanes.W))
  val busy = Output(Bool())

  /** The lane being calibrated, while `busy`. */
  val lane = Output(UInt(log2Ceil(numLanes max 2).W))
}

/** Calibrates the DCCs of `numLanes` lanes, one lane at a time. It runs on the
  * PHY test clock.
  *
  * A full calibration of a lane runs five searches, each a bang-bang loop on
  * the comparator's decision: steps of `coarse` every `coarseEvery` periods
  * until a step reverses (actuator searches only), then steps of one every
  * `fineEvery` periods until one reverses (at most `settleMax`), then the mean
  * of `2^avgLog2` more fine steps.
  *   1. The actuator's code from `startCode`, inputs straight, RDAC at
  *      `target`, without the mean.
  *   1. The RDAC's code, inputs straight, actuator held.
  *   1. The RDAC's code, inputs swapped. Half the difference of the two means
  *      is the comparator's offset in RDAC steps, `n`.
  *   1. The actuator's code, inputs straight, RDAC at `target + n`.
  *   1. The actuator's code, inputs swapped, RDAC at `target - n`.
  * The lane then holds the code nearest the mean of the last two locks, with
  * sensing off.
  *
  * In continuous mode each later pass over a lane runs searches 2 to 5 from its
  * held code, the actuator searches with fine steps only, so the live code
  * moves only a step or two from lock while it does. The lane gets the new code
  * when the pass ends.
  *
  * Each lane belongs to a clock group (`laneGroup`). While a group's divided
  * clock is stopped, its lane's filter would integrate a dead clock, so the
  * controller disconnects the filter (it holds) and stops `cmp_clk`. When the
  * clock is back it waits `settle` periods and restarts the search it was in,
  * which drops any decision taken while the stop went unseen.
  */
class DccController(val laneGroup: Seq[Int]) extends Module {
  val numLanes = laneGroup.length
  val numGroups = laneGroup.max + 1
  require(numLanes >= 1 && laneGroup.forall(_ >= 0))
  val io = IO(new DccControllerIO(numLanes, numGroups))

  private val laneW = log2Ceil(numLanes max 2)
  private val sumW = 16
  private val valW = 10
  private val p = io.params.search
  private val tp = io.params.timing

  // Comparator decisions and clock activity, synchronized.
  val qSync = VecInit(
    io.cmpQ.map(q => freechips.rocketchip.util.SynchronizerShiftReg(q, 2))
  )
  io.cmpQSync := qSync
  val groupActive = VecInit(io.groupToggle.map { t =>
    val s = freechips.rocketchip.util.SynchronizerShiftReg(t, 2)
    val prev = RegNext(s, false.B)
    val idle = RegInit(255.U(8.W))
    idle := Mux(s =/= prev, 0.U, Mux(idle === 255.U, idle, idle + 1.U))
    idle < tp.activityWindow
  })
  io.groupActive := groupActive
  val laneActive = VecInit(laneGroup.map(groupActive(_)))

  val half = Mux(tp.halfPeriod < 3.U, 3.U(4.W), tp.halfPeriod)
  val lastPhase = (half << 1) - 1.U
  val decidePhase = half + 2.U
  val avg = (1.U(9.W) << p.avgLog2)(8, 0)
  val roundShift = p.avgLog2 +& 1.U
  val calibrating = io.mode =/= DccMode.OpenLoop.U
  val continuous = io.mode === DccMode.Continuous.U

  // Per-lane results.
  val resCode = RegInit(VecInit(Seq.fill(numLanes)(0.S(Dcc.CodeWidth.W))))
  val resRdac = RegInit(
    VecInit(Seq.fill(numLanes)(Dcc.RdacMid.U(Dcc.RdacWidth.W)))
  )
  val calibrated = RegInit(0.U(numLanes.W))

  // Sequencing.
  val busy = RegInit(false.B)
  val inPass = RegInit(false.B)
  val lane = RegInit(0.U(laneW.W))
  val pending = RegInit(0.U(numLanes.W))
  val tracking = RegInit(false.B)
  val idleLeft = RegInit(0.U(16.W))

  // The comparator's clock and the decision it returns.
  val phase = RegInit(0.U(5.W))
  val decision = RegInit(false.B)
  val settleLeft = RegInit(0.U(6.W))
  val needRestart = RegInit(false.B)

  // The search, as `dcc_cal.va` keeps it.
  val code = RegInit(0.S(Dcc.CodeWidth.W))
  val rc = RegInit(Dcc.RdacMid.U(Dcc.RdacWidth.W))
  val swp = RegInit(false.B)
  val search = RegInit(0.U(3.W))
  val stage = RegInit(0.U(2.W))
  val cnt = RegInit(0.U(6.W))
  val last = RegInit(0.S(2.W))
  val nfine = RegInit(0.U(6.W))
  val nsum = RegInit(0.U(9.W))
  val sum = RegInit(0.S(sumW.W))
  val sum2 = RegInit(0.S(sumW.W))
  val sum3 = RegInit(0.S(sumW.W))
  val rset = RegInit(Dcc.RdacMid.U(Dcc.RdacWidth.W))
  // Where the current search started, to restart it after a clock stop.
  val searchCode = RegInit(0.S(Dcc.CodeWidth.W))
  val searchRc = RegInit(Dcc.RdacMid.U(Dcc.RdacWidth.W))

  // Stage a search starts in: the RDAC searches and every tracking search
  // skip the coarse steps.
  def firstStage(s: UInt, track: Bool): UInt =
    Mux(s === 1.U || s === 2.U || track, 1.U, 0.U)

  def clearSearch(): Unit = {
    cnt := 0.U
    last := 0.S
    nfine := 0.U
    nsum := 0.U
    sum := 0.S
    phase := 0.U
    settleLeft := p.settle
  }

  def beginLane(l: UInt, track: Bool): Unit = {
    inPass := true.B
    lane := l
    tracking := track
    val s = Mux(track, 1.U, 0.U)
    val c = Mux(track, resCode(l), p.startCode)
    search := s
    stage := firstStage(s, track)
    code := c
    rc := p.target
    swp := false.B
    sum2 := 0.S
    sum3 := 0.S
    rset := p.target
    searchCode := c
    searchRc := p.target
    needRestart := false.B
    clearSearch()
  }

  val laneOn = laneActive(lane)
  val myQ = qSync(lane)

  when(!calibrating) {
    busy := false.B
    inPass := false.B
  }.elsewhen(io.start && !busy) {
    val mask = io.laneMask
    when(mask.orR) {
      busy := true.B
      pending := mask
      calibrated := calibrated & ~mask
      beginLane(PriorityEncoder(mask), false.B)
    }
  }.elsewhen(busy && !inPass) {
    // Continuous mode, between two lanes.
    when(idleLeft =/= 0.U) {
      idleLeft := idleLeft - 1.U
    }.otherwise {
      val todo = Mux(pending.orR, pending, io.laneMask)
      when(todo.orR) {
        val next = PriorityEncoder(todo)
        pending := todo
        beginLane(next, calibrated(next))
      }.otherwise {
        busy := false.B
      }
    }
  }.elsewhen(busy && !laneOn) {
    // The lane's clock is stopped: hold the filter, stop the comparator, and
    // restart this search once the clock is back.
    needRestart := true.B
    phase := 0.U
  }.elsewhen(busy && needRestart) {
    needRestart := false.B
    code := searchCode
    rc := searchRc
    stage := firstStage(search, tracking)
    clearSearch()
  }.elsewhen(busy) {
    phase := Mux(phase === lastPhase, 0.U, phase + 1.U)
    when(phase === decidePhase) {
      decision := myQ
    }
    when(phase === lastPhase && settleLeft =/= 0.U) {
      settleLeft := settleLeft - 1.U
    }
    when(phase === lastPhase && settleLeft === 0.U) {
      // One step of `dcc_cal.va`, on the decision from this period's edge.
      val dec = Mux(phase === decidePhase, myQ, decision)
      val up = dec === swp
      val dir = Mux(up, 1.S(2.W), -1.S(2.W))
      val isRef = search === 1.U || search === 2.U
      val v0 = Wire(SInt(valW.W))
      v0 := Mux(isRef, rc.zext, code)
      val lo = Mux(isRef, 0.S(valW.W), Dcc.CodeMin.S(valW.W))
      val hi = Mux(isRef, Dcc.RdacMax.S(valW.W), Dcc.CodeMax.S(valW.W))
      val v = WireDefault(v0)
      val next = WireDefault(false.B)
      val sumN = WireDefault(sum)
      val cntN = cnt + 1.U
      cnt := cntN
      when(stage === 0.U && cntN >= p.coarseEvery) {
        cnt := 0.U
        when(last =/= 0.S && dir =/= last) {
          v := v0 +% dir
          stage := 1.U
          nfine := 1.U
          last := dir
        }.otherwise {
          val vc = v0 +% Mux(up, p.coarse.zext, -(p.coarse.zext))
          v := vc
          last := dir
          when(vc >= hi || vc <= lo) {
            stage := 1.U
            nfine := 0.U
            last := -dir
          }
        }
      }.elsewhen(stage === 1.U && cntN >= p.fineEvery) {
        cnt := 0.U
        val nf = nfine + 1.U
        nfine := nf
        last := dir
        when((last =/= 0.S && dir =/= last) || nf >= p.settleMax) {
          stage := 2.U
          sumN := 0.S
          nsum := 0.U
          next := search === 0.U
        }
        when(
          !(search === 0.U && ((last =/= 0.S && dir =/= last) ||
            nf >= p.settleMax))
        ) {
          v := v0 +% dir
        }
      }.elsewhen(stage === 2.U && cntN >= p.fineEvery) {
        cnt := 0.U
        sumN := sum +% v0
        val ns = nsum + 1.U
        nsum := ns
        when(ns < avg) {
          v := v0 +% dir
        }.otherwise {
          next := true.B
        }
      }
      sum := sumN
      val vc = Mux(v > hi, hi, Mux(v < lo, lo, v))
      when(isRef) {
        rc := vc.asUInt(Dcc.RdacWidth - 1, 0)
      }.otherwise {
        code := vc(Dcc.CodeWidth - 1, 0).asSInt
      }
      when(next) {
        val s = search + 1.U
        val nCode =
          WireDefault(Mux(isRef, code, vc(Dcc.CodeWidth - 1, 0).asSInt))
        val nRc = WireDefault(Mux(isRef, vc.asUInt(Dcc.RdacWidth - 1, 0), rc))
        val twoT = p.target << 1
        switch(search) {
          is(1.U) {
            sum2 := sumN
            swp := true.B
          }
          is(2.U) {
            val rlo = Mux(twoT > Dcc.RdacMax.U, twoT - Dcc.RdacMax.U, 0.U)
            val rhi = Mux(twoT < Dcc.RdacMax.U, twoT, Dcc.RdacMax.U)
            val r = p.target.zext +& ((sum2 -& sumN +& avg.zext) >> roundShift)
            val rClamped = Mux(
              r > rhi.zext,
              rhi,
              Mux(r < rlo.zext, rlo, r.asUInt)
            )(Dcc.RdacWidth - 1, 0)
            rset := rClamped
            nRc := rClamped
            swp := false.B
          }
          is(3.U) {
            sum3 := sumN
            // In range: `rset` was clamped so that its mirror is.
            nRc := (twoT - rset)(Dcc.RdacWidth - 1, 0)
            swp := true.B
          }
          is(4.U) {
            val c = (sum3 +& sumN +& avg.zext) >> roundShift
            val cClamped = Mux(
              c > Dcc.CodeMax.S,
              Dcc.CodeMax.S,
              Mux(c < Dcc.CodeMin.S, Dcc.CodeMin.S, c)
            )(Dcc.CodeWidth - 1, 0).asSInt
            nCode := cClamped
            nRc := rset
            swp := false.B
          }
        }
        code := nCode
        rc := nRc
        search := s
        stage := firstStage(s, tracking)
        cnt := 0.U
        last := 0.S
        nfine := 0.U
        searchCode := nCode
        searchRc := nRc
        settleLeft := 0.U
        when(search === 4.U) {
          // This lane is done.
          resCode(lane) := nCode
          resRdac(lane) := rset
          calibrated := calibrated | UIntToOH(lane, numLanes)
          val left = pending & ~UIntToOH(lane, numLanes)
          pending := left
          when(continuous) {
            inPass := false.B
            idleLeft := tp.trackInterval
          }.elsewhen(left.orR) {
            beginLane(PriorityEncoder(left), false.B)
          }.otherwise {
            busy := false.B
            inPass := false.B
          }
        }
      }
    }
  }

  // Pins. The comparator clock goes out of a flop per lane, so a lane change
  // can't glitch it.
  for (i <- 0 until numLanes) {
    val mine = busy && inPass && lane === i.U
    val engaged = mine && laneOn && !needRestart
    val cal = Wire(new DccPinsIO)
    cal.code := Mux(mine, code, resCode(i))
    cal.band := io.band
    cal.rdac := Mux(mine, rc, resRdac(i))
    cal.swap := mine && swp
    cal.senseEn := engaged
    cal.cmpClk := RegNext(engaged && phase < half, false.B)
    io.pins(i) := Mux(calibrating, cal, io.openLoop(i))
  }
  io.resultCode := resCode
  io.resultRdac := resRdac
  io.calibrated := calibrated
  io.busy := busy
  io.lane := lane
}
