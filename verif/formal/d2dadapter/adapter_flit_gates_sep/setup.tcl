# Mainband is cut, and only the mainband uses the divided clocks. The
# remaining logic runs on the control clock, so the tool may treat it as the one
# clock.
clock -clear
clock clk
clock tx_clk
clock rx_clk
