package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

/** States of MBTRAIN that run a Data to Clock test, and which side starts it.
  */
object MBTrainOperation {

  case class Row(
      state: LTSMState.Type,
      section: String,
      txInitiated: Boolean,
      phrase: String
  )

  import LTSMState._

  // From the spec. A state may skip its test if it isn't needed, which only the
  // tuner knows.
  val table: Seq[Row] = Seq(
    Row(
      sMBTRAIN_VALVREF,
      "4.5.3.4.1",
      txInitiated = false,
      "UCIe Module optimizes Vref on its Valid Receiver ... " +
        "Receiver-initiated Data-to-Clock point tests"
    ),
    Row(
      sMBTRAIN_DATAVREF,
      "4.5.3.4.2",
      txInitiated = false,
      "The UCIe Module optimizes data Vref ... " +
        "Receiver-initiated Data-to-Clock point tests"
    ),
    Row(
      sMBTRAIN_VALTRAINCENTER,
      "4.5.3.4.6",
      txInitiated = true,
      "The UCIe Module must perform one or more Transmitter-initiated " +
        "Data-to-Clock eye width sweeps"
    ),
    Row(
      sMBTRAIN_VALTRAINVREF,
      "4.5.3.4.7",
      txInitiated = false,
      "Step 2 is optional and implementation-specific"
    ),
    Row(
      sMBTRAIN_DATATRAINCENTER1,
      "4.5.3.4.8",
      txInitiated = true,
      "The UCIe Module must perform one or more Transmitter-initiated " +
        "Data-to-Clock eye width sweeps"
    ),
    Row(
      sMBTRAIN_DATATRAINVREF,
      "4.5.3.4.9",
      txInitiated = false,
      "Step 2 is optional and implementation-specific"
    ),
    Row(
      sMBTRAIN_RXDESKEW,
      "4.5.3.4.10",
      txInitiated = false,
      "Step 3 is optional and implementation specific"
    ),
    Row(
      sMBTRAIN_DATATRAINCENTER2,
      "4.5.3.4.11",
      txInitiated = true,
      "The UCIe Module must perform one or more Transmitter-initiated " +
        "Data-to-Clock eye width sweeps"
    ),

    // DATACENTER2 below is a typing error of the spec itself
    Row(
      sMBTRAIN_LINKSPEED,
      "4.5.3.4.12",
      txInitiated = true,
      "The UCIe Module must perform a Transmitter-initiated Data-to-Clock " +
        "point test ... with the final clock sampling phase calculated in " +
        "the previous MBTRAIN.DATACENTER2 state"
    )
  )

  val noOperation: Seq[LTSMState.Type] = Seq(
    sMBTRAIN_SPEEDIDLE,
    sMBTRAIN_TXSELFCAL,
    sMBTRAIN_RXCLKCAL,
    sMBTRAIN_REPAIR
  )

  require(
    table.map(_.state).distinct.size == table.size,
    "an MBTRAIN sub-state appears twice in the operation table"
  )

  // Build fails if a new state of MBTRAIN isn't added here
  val mbTrainStates =
    LTSMState.specEncoding.filter(_._1.startsWith("MBTRAIN.")).map(_._3)
  require(
    (table.map(_.state) ++ noOperation).toSet == mbTrainStates.toSet,
    "every MBTRAIN sub-state must either run a sec 4.5.3.4 link operation or " +
      s"be listed as running none; classified " +
      s"${(table.map(_.state) ++ noOperation).size} of ${mbTrainStates.size}"
  )

  def hasOperation(state: LTSMState.Type): Bool =
    table.map(r => state === r.state).reduce(_ || _)

  // Our Transmitter starts the test of a state, not our Receiver
  def txInitiated(state: LTSMState.Type): Bool =
    MuxLookup(state.asUInt, false.B)(
      table.map(r => r.state.asUInt -> r.txInitiated.B)
    )
}
