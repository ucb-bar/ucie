# Assertion on the order has to follow all eight entries of the result FIFO
# at once, and coverage can't measure that form within hours. One helper for
# each entry therefore states that the FIFO holds the entry the checker expects.
set clocking_event {@(posedge clk) disable iff (rst)}
set fifo_path trainer.fifo
assert -name assert_trainer_inv_fifo_level "$clocking_event \
  $fifo_path.io_count == u_fv.expected_level &&
  $fifo_path.enq_ptr_value == u_fv.write_index &&
  $fifo_path.deq_ptr_value == u_fv.read_index"
assert -name assert_trainer_inv_fifo_sequence_number \
  "$clocking_event trainer.seqCounter == u_fv.next_sequence_number"
for {set entry_index 0} {$entry_index < 8} {incr entry_index} {
  assert -name assert_trainer_inv_fifo_slot_$entry_index "$clocking_event
    {1'b0, 3'(3'd$entry_index - u_fv.read_index)} < u_fv.expected_level |->
    $fifo_path.ram_ext.Memory\[$entry_index\] ==
      u_fv.expected_entries\[$entry_index\]"
}
prove -property [get_property_list \
  -include {name *assert_trainer_inv_fifo_* type assert}] -time_limit 10m
prove -property [get_property_list -include {type {assert cover}}] \
  -with_proven -time_limit 30m
