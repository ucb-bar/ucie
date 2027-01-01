# Received message is read for its opcode, MsgCode, MsgSubcode,
# MsgInfo[2:0] and Data[15:0]. Every other field is reserved, or used only
# by the Advanced Package, for each MBINIT message a Standard Package link
# exchanges.
set read {{0 4} {14 21} {32 42} {64 79}}
cov_waive_unread MBInitView {"rx_data} $read \
  "Reserved or Advanced Package fields of a received message"
cov_waive_unread {MBInitSM MBInitRequester MBInitResponder
                  SidebandMessageExchanger.*} {rx_bits_data(_0)?} $read \
  "Reserved or Advanced Package fields of a received message"
# Resp is read only for MsgInfo[2:0] and Data[15:0]
cov_waive_unread {MBInitRequester MBInitResponder SidebandMessageExchanger.*} \
  {(_sbMsgExchanger_io_resp_bits|io_resp_bits(_0)?)} {{40 42} {64 79}} \
  "Reserved or Advanced Package fields of a received resp"
# REVERSALMB result covers 16 Lanes, and only UCIe-A uses the upper 48 bits
cov_waive_no_reader toggle MBInitRequester \
  {"mbi\.requester\.perLaneResults\[(1[6-9]|[2-5]\d|6[0-3])\]"} \
  "Result bits of Lanes a Standard Package link does not have"
# REPAIRVAL reads the verdict of the Valid Lane from the bit of Lane 0. The
# reader has the same verdict in a separate bit, which only the point tests
# read.
cov_waive_no_reader toggle {MBInitView|MBInitSM|MBInitResponder} \
  {"(pr_resp_valid_lane|mbi\.(responder\.)?io_\S+_validStatus(_0)?)"} \
  "Second copy of the Valid Lane's verdict, equal to the one MBINIT reads by\
   assert_pattern_reader_lane_pass_matches_model and assert_pattern_reader_valid_pass_matches_model"
# LTSM advertises at most 32 GT/s and no sideband feature extensions, so
# the rate's top bit and SBFE never rise. neg_bits packs the negotiated
# settings, and bits 3 and 10 are those two.
set scope {"((mbi\.(responder\.)?)?(io_negotiatedPhySettings_bits_}
append scope {|io_phyParams_localPhySettings_bits_)}
append scope {(maxDataRate(_0)?\[3\]|sbFeatExt(_0)?)}
append scope {|mbi\.localNegotiated(MaxDataRate\[3\]|SbFeatExt)}
append scope {|mbi\.negotiatedMaxRate\[3\]|neg_rate\[3\]|neg_sfes}
append scope {|neg_bits\[(3|10)\]|_mbi_io_negotiatedPhySettings_bits_}
append scope {(maxDataRate\[3\]|sbFeatExt)}
append scope {|mbi\.responder\.mbInitParamRespDataBits\[(3|14)\])"}
cov_waive Unreachable toggle {MBInitView|MBInitSM|MBInitResponder} $scope \
  "Above 32 GT/s or SBFE, unreachable under\
  assume_ltsm_to_mbinit_settings_within_scope, which\
   link_training_sm proves as assert_ltsm_to_mbinit_settings_within_scope\
   from what the register block\
   proves as assert_adapter_regs_rate_in_scope and\
   assert_adapter_regs_no_sideband_feature_extension"
cov_waive_empty MBInitRequester
# No MBINIT step uses the point test's cumulative verdict
set cum {"(d2c_tx_cumulative\[[01]\]}
append cum {|\S+_ptTestResults_bits_cumulative_(valid|bits)(_0)?)"}
cov_waive_no_reader toggle {MBInitView|MBInitSM|MBInitRequester} $cum \
  "MBINIT reads a point test's result Lane by Lane, not its cumulative verdict"
