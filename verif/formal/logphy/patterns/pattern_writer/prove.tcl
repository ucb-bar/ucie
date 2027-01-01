# Reference counts UI and the writer counts words. So all rules depend on
# the helpers that relate the two, and each helper on the ones before it.
foreach p {*.assert_pattern_writer_inv_counters
           *.assert_pattern_writer_inv_carried_ui *.assert_pattern_writer_inv_*} {
  prove -property [get_property_list -include "name $p type assert"] \
    -with_proven -time_limit 20m
}
prove -property [get_property_list -include {type {assert cover}}] \
  -with_proven -time_limit 60m
