# One rule samples the clock pin in each half of the period, so the clock is
# checked at both of its edges. With one edge only, a stopped clock pin ends
# the run in an error instead of a failing check. The inputs still change at
# the rising edge alone.
clock -clear
clock clk -both_edges
clock -rate -default clk
# Flow holds rst low after the start, but a reset in mid packet needs
# checking. So rst is free after the first period, which clears the
# resettable flops.
reset -none
assume -bound 2 -name assume_serializer_starts_in_reset {rst}
prove -all -time_limit 30m
# Coverage takes no account of what is proven. So the bound of the count of
# serial ones, once proven, goes in as an assume for it, and the tool finds the
# count's upper bits unreachable by itself.
set count [get_property_list -include {name *assert_serializer_inv_two_at_most}]
if {[get_status $count] ne "proven"} { error "the bound of the count failed" }
if {$is_coverage_run} {
  assume -from_assert $count
  # New assume voids the covers' traces, so they are found again
  prove -all -time_limit 30m
}
