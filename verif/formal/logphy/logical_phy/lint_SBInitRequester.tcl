# Pattern counter stops at 1 ms, below its top value, so it never wraps.
# This bound is proven first, as the tool can't find it without help.
task -set <SL_AUTO_FORMAL_OVERFLOW>
assert -name h_pattern {sendPatternCounter <= 20'hC34FF}
prove -property [get_property_list -include {name *h_* type assert}] \
  -time_limit 5m
prove -property [get_property_list -include {type assert}] -with_proven \
  -time_limit 5m
