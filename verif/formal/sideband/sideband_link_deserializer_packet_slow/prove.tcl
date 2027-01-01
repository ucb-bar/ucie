# PACKET receiver with a consumer that lets a packet wait for any time. A
# packet may be lost then. The chain of steps is that of the other target, but
# for the queue.
set slow 1
source $verif_root/formal/sideband/sideband_link_deserializer_packet/prove.tcl
