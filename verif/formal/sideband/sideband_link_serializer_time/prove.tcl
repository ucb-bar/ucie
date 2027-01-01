# Reset in mid packet needs checking, so rst is free after the first cycle,
# which clears the resettable flops
reset -none
assume -bound 1 -name assume_serializer_time_starts_in_reset {rst}
# Serializer's own target proves these. Only the assumption on the opcodes
# is needed here.
foreach p [get_property_list -include {name *u_input.* type {assert cover}}] {
  set checked_by_target($p) sideband_link_serializer
  if {[get_property_info $p -list type] eq "assert"} { assert -disable $p } \
  else { cover -disable $p }
}
prove -all -time_limit 30m
