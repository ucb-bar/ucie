# With both clocks free a second word is too deep to reach, and toggling a bit
# requires one. Here the clocks run in step, which free clocks also allow.
assume -name reach_clk {##1 $changed(clk)}
assume -name reach_rx_clk {rx_clk == clk}
