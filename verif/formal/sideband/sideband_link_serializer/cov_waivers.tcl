cov_waive_no_reader toggle SidebandLinkSerializer \
  {"dut\.(accept(Raw|PacketNoData|PacketWithData)|inputIsWoData)"} \
  "Name of an event that the design doesn't use"
cov_waive Unreachable toggle SidebandLinkSerializer \
  {"dut\.beatCount\[[23]\]"} \
  "A packet has at most two serial ones, by assert_serializer_inv_two_at_most"
