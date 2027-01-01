# Register behind this pin takes the value of the previous clock, which is
# unknown in the first clock. The LTSM's state is RESET then.
assume -name assume_link_termination_training_starts_in_reset \
  {@(posedge clk) $past(rst, 1, 1'b1, @(posedge clk)) |-> open_phyStatus_ltState == 4'h0}
