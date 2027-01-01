# In the chip the reset is linkReset, which a flop on clk holds for one cycle.
# The deserializer's flops on clk only take it with an edge of clk there, and
# linkReset has one. So the reset has one edge here too, and no more. Flops
# without a reset still start at any value.
set sequence [open reset_sequence.txt w]
puts $sequence "rst 1\nclk 0\n2\nclk 1\n2\nrst 0\n$"
close $sequence
reset -sequence reset_sequence.txt
