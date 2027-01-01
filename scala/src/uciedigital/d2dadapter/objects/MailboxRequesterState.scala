package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._

/** Steps of a register access to the remote. */
object MailboxRequesterState extends ChiselEnum {
  val idle, offer, awaitingCommit, outstanding, response = Value
}
