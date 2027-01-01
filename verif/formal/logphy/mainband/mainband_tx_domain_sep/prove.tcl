# Same checker as mainband_tx_domain, so the same lemmas. Only in this build
# the copy of the gate lags, so a word can start while the gate is closed. The
# word is cut after part of it was sent, and the next Active still sends its
# remaining bytes.
set ck {@(posedge clk) disable iff (rst)}
cover -name cover_mainband_tx_domain_late_offer "$ck u_fv.ctrl_mainbandActive &&
  !ctrl_trdyEnable && trdy_open && !u_fv.u_gate_cut.offer ##1
  u_fv.ctrl_mainbandActive && !ctrl_trdyEnable && trdy_open &&
  u_fv.u_gate_cut.offer"
cover -name cover_mainband_tx_domain_late_offer_withdrawn "$ck\
  u_fv.late_offer_withdrawn &&
  u_fv.offer_withdrawn && !trdy_open && \$past(trdy_open)"
cover -name cover_mainband_tx_domain_byte_after_late_offer "$ck\
  u_fv.late_offer_withdrawn &&
  u_fv.u_link.retrain_seen && u_fv.must_be_active ##\[1:\$\]
  u_fv.word_active && u_fv.tracking && u_fv.tracked_byte_on_lane"
source [file join [file dirname [info script]] .. mainband_tx_domain prove.tcl]
