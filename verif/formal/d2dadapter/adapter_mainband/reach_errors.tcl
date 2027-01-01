# Lane error lasts for 64 edges, and so does the time between two of them. A
# second error is therefore deep, and it is reached in short steps.
source $verif_root/formal/flow/walk.tcl
set errors {}
foreach is {0 1 0} {
  for {set i 8} {$i <= 64} {incr i 8} {
    lappend errors "@(posedge u_parity.rx_clk) disable iff (u_parity.rx_rst) \
      u_parity.rx_error == $is && u_parity.level_edges == 7'd$i"
  }
}
walk errors $errors \
    {*cover_mainband_parity_second_error *assert_mainband_parity_error_reported_only_once*
  *assume_mainband_parity_error_level_lasts_64_edges* \
      *assert_adapter_mainband_inv_error_level_age_bounded*} 10m
