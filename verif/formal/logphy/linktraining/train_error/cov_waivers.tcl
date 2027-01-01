# Received message is read for its opcode, MsgCode and MsgSubcode. The
# TRAINERROR messages carry no MsgInfo or data.
set mods {TrainErrorView TrainErrorRequester TrainErrorResponder
          SidebandMessageExchanger.*}
cov_waive_unread $mods {(rx_data|io_sbLaneIo_rx_bits_data(_0)?)} \
  {{0 4} {14 21} {32 39}} "Reserved fields of a received TRAINERROR message"
