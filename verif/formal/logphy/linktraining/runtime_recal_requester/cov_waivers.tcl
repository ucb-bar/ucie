# Received message is read for its opcode, MsgCode, MsgSubcode and, for the
# adjust resp, MsgInfo[1:0]. Every other field is reserved.
set mods {RuntimeRecalRequester SidebandMessageExchanger.*}
set why "Reserved fields of a received recalibration message"
set rx {(Exch\.io_sbLaneIo|SbLaneIo)_rx_bits_data(_0)?}
cov_waive_unread RuntimeRecalRequesterView {"rx_data} \
  {{0 4} {14 21} {32 41}} $why
cov_waive_unread $mods "adjust$rx" {{0 4} {14 21} {32 41}} $why
cov_waive_unread $mods "pattern$rx" {{0 4} {14 21} {32 39}} $why
set resp {(_adjustExch_io_resp_bits|adjustExch\.io_resp_bits(_0)?)}
cov_waive_unread $mods $resp {{40 41}} $why

# Outside an adjust the counter only holds its value, and sending the next
# adjust req clears the counter before anything reads it
cov_waive_empty RuntimeRecalRequester
