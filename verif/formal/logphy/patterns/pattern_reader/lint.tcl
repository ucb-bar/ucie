# Iteration counts of the Lanes and of Valid stop at the threshold, which is
# 16 for a consecutive count, so they never overflow. The tool does not find
# this bound in two hours without help. So the bound is proven first, and the
# overflow checks use it. The logical PHY uses this file for its own copy of the
# reader, whose signals have no path in front.
if {![info exists reader]} { set reader dut. }
task -set <SL_AUTO_FORMAL_OVERFLOW>
set all_assertions [get_property_list -include {type assert}]
set is_consecutive_register ${reader}doConsecutiveCountReg
assert -name h_threshold \
  "$is_consecutive_register |-> ${reader}errorThresholdReg == 16'd16"
for {set i 0} {$i < 17} {incr i} {
  assert -name h_count_$i \
    "$is_consecutive_register |->
      ${reader}patternCounterReg_$i <= ${reader}errorThresholdReg"
}
prove -property [get_property_list -include {name *h_threshold type assert}]
prove -property [get_property_list -include {name *h_count_* type assert}] \
  -with_proven -time_limit 10m
prove -property $all_assertions -with_proven -time_limit 20m
