# Timeout is a free 24 bit setting, which no engine can reach by counting,
# so the checker's count is first tied to the design's
assert -name h_owed {@(posedge clk) disable iff (rst) reqT.waitingOnPeer |->
  reqT.timedOut_cycles == u_fv.u_reqt.g_timeout.edge_pending_cycles}
prove -property <embedded>::h_owed -time_limit 10m
prove -property [get_property_list -include {type {assert cover}}] \
  -with_proven -time_limit 30m
