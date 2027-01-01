# Checks of the stream and of the groups require that each lane register
# equals the spec register. That is proven first, from the step counts and then
# bit by bit. The groups then depend only on the stream, which is proven UI by
# UI before them.
set all [get_property_list -include {type assert}]
foreach step {step_count next_state_bit state_matches_spec stream_bit
              stream_matches_spec group_descrambled} {
  prove -with_proven \
    -property [lsearch -all -inline -regexp $all \
      "assert_mainband_rx_descrambler_$step\$"]
}
prove -all -with_proven
