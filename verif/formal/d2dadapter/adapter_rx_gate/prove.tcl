# Receive gate of the Adapter. The checker and its lemmas are those of the
# Physical Layer. Here a ClockWatch counts the cycles without a clock edge.
set quiet watch.quiet
source $verif_root/formal/logphy/mainband/mainband_rx_gate/prove.tcl
