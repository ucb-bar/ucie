# Flow holds rst low after the start, but a reset in mid exchange needs
# checking. So rst is free after one cycle, which clears the resettable flops.
reset -none
assume -bound 1 -name assume_message_exchanger_starts_in_reset {rst}
prove -all -time_limit 30m
