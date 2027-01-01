# Next values of the write count, which the checker drives. They follow the
# design's own logic except for an edge that LinkError tears.
stopat {dut.queue.source.widx_incremented dut.queue.source.widx
  dut.queue.source.ready}
# Either reset may come at any time
free_reset
