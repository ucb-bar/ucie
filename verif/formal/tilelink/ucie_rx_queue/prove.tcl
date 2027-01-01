# Facts about the queue internals are proven first, each group using those
# before it, and the rules depend on them
set facts [get_property_list -include {name *u_facts.* type assert}]
set later {_bin order held before_use writer_seen ends_in_time same_count drop_found early_words
  watched_word stays_down none_seen early_watched word_moves room}
prove -property [lsearch -all -inline -not -regexp $facts [join $later |]] \
  -time_limit 30m
foreach group $later {
  prove -property [lsearch -all -inline -regexp $facts $group] \
    -with_proven -time_limit 30m
}
prove -property [get_property_list -include {type {assert cover}}] \
  -with_proven -time_limit 60m
# Checks the logic that setup.tcl cuts, in a task without the cut
task -create as_built -source_task <embedded> \
  -copy {*u_fv.assert_next_*}
prove -property [get_property_list -task as_built -include {type assert}] \
  -time_limit 10m
