# FDI delivers only completions and the block sends no packet, so the queues of
# the config path stay empty and no credit is pending. The coverage and xprop
# runs prove these facts themselves and use only the proven ones.
set node dut.sidebandChannel.fdiIntfNode
set facts [list "!$node.deserializer.dataReg_0\[2\]" \
  "$node.rxCreditsPending == 0" "$node.totalCreditsOwed == 0" \
  "!$node.priorityQueue.queues_1.full"]
foreach q {priorityQueue.queues_0 priorityQueue.queues_2 \
           priorityQueue.queues_3 txQueues_0 txQueues_1 txQueues_2 txQueues_3} {
  foreach s {enq_ptr_value deq_ptr_value full do_enq} {
    lappend facts "$node.$q.$s == 0"
  }
}
