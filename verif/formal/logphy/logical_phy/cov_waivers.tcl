# Conn app proves the wiring between the PHY's ports and its blocks with
# conn.csv, clocks and resets included
cov_waive_conn
# Pins of the black boxes that the checker reads through a tap of the same wire
cov_waive_same_wire
# Nothing reads the occupancy of the sideband queues
cov_waive_no_reader toggle {Queue1_UInt128|Queue1_SbLinkRxWord} \
  {"lp\.sideband(Tx|Rx)Queue\.io_count"} "Unused queue occupancy"
# Nothing reads the grant number of the arbiter
cov_waive_no_reader toggle {ResetRRArbiter(_\d+)?} \
  {lp\.sidebandTxArbiter\.io_chosen} "The grant number of the arbiter, which nothing reads"
