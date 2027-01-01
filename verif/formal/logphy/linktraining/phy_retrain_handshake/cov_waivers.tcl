# Message is identified by its opcode, MsgCode and MsgSubcode, and the retrain
# encoding is the low three MsgInfo bits, which only the responder reads from
# the remote message. The sideband node routes by the rest of the header and the
# empty data half, and checks parity.
set read {{0 4} {14 21} {32 42}}
set why "Fields the handshake does not decode"
cov_waive_unread PhyRetrainView {"rx_data} $read $why
cov_waive_unread {PhyRetrainSidebandHandshake PhyRetrainResponder
                  SidebandMessageExchanger.*} \
  {(responder\.|io_responderSbLaneIo_)\S*rx_bits_data(_0)?} $read $why
cov_waive_unread {PhyRetrainSidebandHandshake PhyRetrainRequester
                  SidebandMessageExchanger.*} \
  {(requester\.|io_requesterSbLaneIo_)\S*rx_bits_data(_0)?} \
  {{0 4} {14 21} {32 39}} $why
# Response from the responder's exchanger is read only for the encoding
cov_waive_unread {PhyRetrainResponder SidebandMessageExchanger.*} \
  {resp_bits(_0)?} {{40 42}} "Exchanger output bits that the handshake doesn't read"
