# Flow holds rst low after the start, but a reset in mid traffic needs
# checking. So rst is free after one cycle, which clears the resettable flops.
reset -none
assume -bound 1 -name assume_skid_buffer_starts_in_reset {rst}
# Good buffer proves in seconds, so a check still open by then is a failure
prove -all -time_limit 30m
