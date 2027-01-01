# Two of the checks read queues of the config path that stay empty. With three
# clocks the tool does not converge on these checks alone. The facts are proven
# here with the setup of this run, and only proven facts are assumed.
source $verif_root/formal/protocollayer/config_and_status_facts.tcl
set n 0
foreach f $facts { assert -name fact_[incr n] $f }
prove -property [get_property_list -include {name fact_*}] -time_limit 20m
set n 0
foreach f $facts {
  if {[get_status fact_[incr n]] eq "proven"} {
    assume -from_assert fact_$n
  } else { puts "Not a fact: $f" }
}
