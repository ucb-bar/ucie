prove -property [get_property_list -include {type assert}] \
  -engine_mode {Hp Ht N Mp} -time_limit 40m
prove -property [get_property_list -include {type cover}] \
  -engine_mode {Ht B} -time_limit 10m
# Second single injection is too deep for one search
source $verif_root/formal/flow/reach.tcl
reach reach_second * {free} 10m {
  {u_fv.is_single && u_fv.in_force && u_fv.from_off && u_fv.has_injection}
  {u_fv.is_single && u_fv.in_force && u_fv.from_off &&
    u_fv.broken_since == 2'd1 && !busy}
}
# Second injection after software changed a single one that wasn't sent yet
reach reach_changed *single_error_injected_once* {free} 10m {
  {u_fv.is_single && u_fv.in_force && u_fv.from_off && u_fv.has_injection &&
    busy && u_fv.broken_since == 2'd0}
  {u_fv.is_single && u_fv.from_single && u_fv.has_injection &&
    u_fv.broken_since == 2'd0}
  {u_fv.is_single && u_fv.from_single && u_fv.has_injection &&
    u_fv.broken_since == 2'd1}
}
# Good flits of an interval are reached one after the other
foreach good {0 1 2 3 4 5 6} {
  lappend eight "u_fv.is_periodic && u_fv.count == 2'b01 &&
    u_fv.after_broken && u_fv.good == 7'd$good"
}
reach reach_eight * {free} 10m $eight
