# Same checker and the same order of proofs as with 4 credits, here with
# the credits the chip has. The queues are eight times as deep.
set join_limit 30m
# Rule on the last credit depends on two guarantees of other blocks. No
# other rule may use those, so they hold in a separate stage at the end.
set own_stage {\.u_last\.}
assume -disable [lsearch -all -inline -regexp \
  [get_property_list -include {type assume}] $own_stage]
source $verif_root/formal/sideband/logphy_sideband_channel/prove.tcl
source $target_dir/last_credit.tcl

# What this session doesn't check is left to the parallel one
foreach {mine other kind} {asserts covers cover covers asserts assert} {
  if {$session ne $mine} continue
  foreach p [get_property_list -include [list type $kind]] {
    set checked_by_target($p) $other
  }
}
