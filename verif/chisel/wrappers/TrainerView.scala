package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy.{
  DefaultTuner,
  LogPhyTrainerParams,
  PhyTrainIO,
  Trainer,
  TrainerRemoteIO,
  TunerIO
}

/** Trainer with DefaultTuner as its hardware tuner, as in UcieTL. The LTSM and
  * software are free inputs, and the tuner's port is only observed.
  */
class TrainerView(afe: AfeParams) extends RawModule {
  override def desiredName = "TrainerView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val trainer = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new Trainer(afe))
  }
  val tuner = Module(new DefaultTuner(afe))
  trainer.io.hw <> tuner.io

  val p = FlatIO(new Bundle {
    val phyTrainIo = new PhyTrainIO(afe)
    val remote = Input(new TrainerRemoteIO)
    val swJobsEn = Input(Bool())
    val swActive = Output(Bool())
    val hwFullRate = Input(Bool())
    val autoFinishEn = Input(Bool())
    val finishWatermark =
      Input(UInt(LogPhyTrainerParams.residencyWidth.W))
    val sw = Flipped(new TunerIO(afe))
  })
  p.phyTrainIo <> trainer.io.phyTrainIo
  trainer.io.remote := p.remote
  trainer.io.swJobsEn := p.swJobsEn
  p.swActive := trainer.io.swActive
  trainer.io.hwFullRate := p.hwFullRate
  trainer.io.autoFinishEn := p.autoFinishEn
  trainer.io.finishWatermark := p.finishWatermark
  p.sw <> trainer.io.sw

  val hw = IO(Output(chiselTypeOf(trainer.io.hw)))
  hw :#= trainer.io.hw
}
