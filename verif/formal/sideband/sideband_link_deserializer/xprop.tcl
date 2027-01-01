# Word's bits are known because the queue shows a slot only after the word
# is written to it. The helper chain proves that here, on this run's setup,
# and only what it proves is assumed.
source $target_dir/prove.tcl
foreach p [get_property_list -include {type assert status proven}] {
  assume -from_assert $p
}
