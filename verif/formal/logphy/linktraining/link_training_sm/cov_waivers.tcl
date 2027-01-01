# Connectivity checks read each block excluded from this target through a
# tap beside its pin, and the LTSM ports inside the wrapper
cov_waive_conn
# Settings that software cannot program. The tool proves each item unreachable
# under an assumption made here, and d2d_adapter_regs proves that assumption
# with software free to write any register at any time.
set mods {LinkTrainingSM(View)?|MBInitSM}
set scope "unreachable under assume_link_training_settings_within_scope,\
  which the register block\
  proves as"
cov_waive Unreachable toggle $mods \
  {([mM]axDataRate|freqSel|speedMode)\w*\[3\]"} \
  "The rate codes stop at 5, which is 32 GT/s, $scope assert_adapter_regs_rate_in_scope"
cov_waive Unreachable toggle $mods {[sS]bFeatExt\w*"} \
  "Management Transport's extension is never on, $scope\
   assert_adapter_regs_no_sideband_feature_extension"
cov_waive Unreachable toggle LinkTrainingSMView \
  {"mbinit_loc_bits\[(10|3)\]"} \
  "The rate's top bit and Management Transport's extension, $scope\
   assert_adapter_regs_rate_in_scope and assert_adapter_regs_no_sideband_feature_extension"
set width "unreachable under assume_link_training_target_width_x16_or_x8,\
  which the register block\
  proves as assert_adapter_regs_target_width_legal"
set codes {([iI]nitWidthCode|targetWidthCode|mbinit_width_code|restoreCode)}
cov_waive Unreachable toggle $mods [append codes {\w*\[[02]\]"}] \
  "Link Control asks for x16, 011b, or x8, 001b, which differ in one bit,\
   $width"
cov_waive Unreachable toggle {LinkTrainingSM(View)?} \
  {"(ltsm\.io_)?localPhyParamSettings_valid(_0)?"} \
  "There are always settings to advertise, by\
   assume_link_training_local_settings_valid, which\
   the register block proves as assert_adapter_regs_settings_valid"
cov_waive Unreachable toggle $mods \
  {(localSettingsValid|io_localPhySettings_valid\w*|mbinit_loc_valid)"} \
  "MBINIT's copy is taken once before the first training and only a reset\
   clears it,\
   assert_link_training_settings_kept_until_reset under\
   assume_link_training_local_settings_valid, which\
   the register block proves as assert_adapter_regs_settings_valid"
# The two message exchangers of the retrain handshake carry whole messages, of
# which the handshake reads the fields that identify the message and the
# encoding
set bits {"ltsm\.retrainSbModule\.\S+\.sbMsgExchanger\.}
append bits {io_(sbLaneIo_rx_bits_data|resp_bits)(_0)?\[\d+\]"}
cov_waive_no_reader toggle {SidebandMessageExchanger_(4|12)} $bits \
  "Nothing reads the data of these two messages, which have none, nor the\
   header fields beside those"
# Only the lowest bit of the mask shifted to a Lane is used, and only the four
# pin number bits that shift the mask
set slices {"ltsm\.(_swRepairLaneInUse_T_6\[([1-9]|1[0-5])\]|}
append slices {stuckAtPin\[[4-6]\])"}
cov_waive_no_reader toggle LinkTrainingSM $slices "Upper bits of two shifts"
cov_waive Unreachable toggle RateRequester {ltsm\.rateRequester\.asked"} \
  "Set by the first request and only a reset clears it, proven with every\
   assume off but the one on reset"

# Requester only assumes that MBTRAIN requests no rate above the Link
# maximum, which mbtrain checks
set bits {ltsm\.rateRequester\.}
append bits {(wanted(Next)?|rate|io_(set_bits|wanted|rate)(_0)?)\[3\]"}
cov_waive Unreachable toggle RateRequester $bits \
  "Checked elsewhere: no rate code reaches 8, by\
  assume_mbtrain_to_ltsm_rate_req_only_in_speedidle, which\
   mbtrain proves as assert_mbtrain_to_ltsm_rate_req_only_in_speedidle"
cov_named_in mbtrain g_mbtrain.assert_mbtrain_to_ltsm_rate_req_only_in_speedidle
# Bits 31 and 29 are the source ID. All senders' messages are assumed to come
# from the Physical Layer, and each sender's own block proves this
set bits {bit "(sbLaneIo_tx_bits_data|ltsm\.io_sbLaneIo_tx_bits_data|}
append bits {ltsm\.txArbiter\.io_out_bits_data)(_0)?\[(29|31)\]"}
cov_waive Unreachable toggle {LinkTrainingSM(View)?|ResetRRArbiter} $bits \
  "Checked elsewhere: every message has the Physical Layer's source ID, by\
   assume_phy_message_packet_is_link_message on the twelve senders, which\
   d2c_engines, mbinit and\
   mbtrain prove of their own as assert_phy_message_packet_is_link_message"
set sent g_packet.g_sender.assert_phy_message_packet_is_link_message
foreach s {txpt txew rxpt rxew txptr txewr rxptr rxewr} {
  cov_named_in d2c_engines u_seq_$s.u_message.$sent
}
cov_named_in mbinit [list u_req_message.$sent u_rsp_message.$sent]
cov_named_in mbtrain [list u_req_message.$sent u_resp_message.$sent]
