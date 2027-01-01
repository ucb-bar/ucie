package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.RdiParams
import edu.berkeley.cs.uciedigital.d2dadapter._

/** Both sides of the parity between the flits, each on its own. */
class LinkParityView(rdiParams: RdiParams) extends RawModule {
  override def desiredName = "LinkParityView"
  private def word = UInt((8 * rdiParams.nBytes).W)

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val tx_on = IO(Input(Bool()))
  val tx_inserts = IO(Input(UInt(3.W)))
  val sink = IO(Input(Bool()))
  val busy = IO(Output(Bool()))
  val path_irdy = IO(Input(Bool()))
  val path_valid = IO(Input(Bool()))
  val path_data = IO(Input(word))
  val path_trdy = IO(Output(Bool()))
  val rdi_irdy = IO(Output(Bool()))
  val rdi_valid = IO(Output(Bool()))
  val rdi_data = IO(Output(word))
  val rdi_trdy = IO(Input(Bool()))

  // Reset from a closed gate. `rst` is that of the Link.
  val rx_clear = IO(Input(Bool()))
  val rx_on = IO(Input(Bool()))
  val rx_inserts = IO(Input(UInt(3.W)))
  val rx_valid = IO(Input(Bool()))
  val rx_data = IO(Input(word))
  val rx_parity = IO(Output(Bool()))
  val rx_errors = IO(Output(UInt(LinkParity.logBytes.W)))

  val tx = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new LinkParityTx(rdiParams.nBytes))
  }
  tx.io.on := tx_on
  tx.io.inserts := tx_inserts
  tx.io.sink := sink
  busy := tx.io.busy
  tx.io.irdy := path_irdy
  tx.io.valid := path_valid
  tx.io.data := path_data
  path_trdy := tx.io.trdy
  rdi_irdy := tx.io.rdi.irdy
  rdi_valid := tx.io.rdi.valid
  rdi_data := tx.io.rdi.data
  tx.io.rdi.trdy := rdi_trdy

  val rx = withClockAndReset(clk, (rst || rx_clear).asAsyncReset) {
    Module(new LinkParityRx(rdiParams.nBytes))
  }
  rx.io.errorReset := rst.asAsyncReset
  rx.io.on := rx_on
  rx.io.inserts := rx_inserts
  rx.io.valid := rx_valid
  rx.io.data := rx_data
  rx_parity := rx.io.isParity
  rx_errors := rx.io.errors
}
