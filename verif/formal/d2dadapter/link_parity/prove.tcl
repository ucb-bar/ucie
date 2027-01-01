# Rules depend on the relation between the counts and sums and those of the
# model
source $verif_root/formal/flow/in_steps.tcl
in_steps [get_property_list -include {type assert}] 2
prove -property [get_property_list -include {name *assert_*_inv_* type assert}] \
  -with_proven -engine_mode {Hp Ht N Mp} -time_limit 60m
# With those proven the rules on the bytes of the Link follow in one step
in_steps [get_property_list -include {type assert}] 2
prove -property [get_property_list -include {type assert}] -with_proven \
  -engine_mode {Hp Ht N Mp} -time_limit 60m
prove -property [get_property_list -include {type cover}] \
  -engine_mode {Ht} -time_limit 3m
# Block has up to 256 KB, so the covers after one are too deep for a search
source $verif_root/formal/flow/reach.tcl
set steps {}
for {set k 1} {$k <= 16} {incr k} {
  set bytes [expr {$k * 16384 - 256}]
  lappend steps "u_fv.tx_sent == 19'd$bytes && !u_fv.tx_due &&
    u_fv.rx_sent == 19'd$bytes && !u_fv.rx_due"
}
set straight {
  {tx_on && rx_on && tx_inserts == 3'd2 && rx_inserts == 3'd2}
  {!sink && !rx_clear && u_fv.lane == 6'd0}
  {path_irdy && path_valid && rx_valid && (rdi_trdy || busy)}
}
reach reach_block * $straight 20m $steps
# Error is cleared half a block after it
reach reach_behind * $straight 20m [concat $steps {
  {u_fv.wrong}
  {rx_errors[0] && !u_fv.rx_due && u_fv.rx_sent == 19'd32768}
  {rx_errors[0] && !u_fv.rx_due && u_fv.rx_sent == 19'd65536}
  {rx_errors[0] && !u_fv.rx_due && u_fv.rx_sent == 19'd98304}
  {rx_errors[0] && !u_fv.rx_due && u_fv.rx_sent == 19'd130816}
}]
