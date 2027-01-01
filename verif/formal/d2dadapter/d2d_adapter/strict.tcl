# Assumptions that only the PHY of this repository meets, or not every
# remote. All of them are off, also for the covers and when the target is
# opened by hand, and only a step with "strict" in its name enables some
# of them. The rule named under each one stays on and holds for every PHY
# and every remote that follows the spec.
# assume_rdi_phy_active_only_when_requested
#     replaced by assume_rdi_phy_pass_from_retrain, _pass_leaves and
#     _pass_ends
# assume_rdi_phy_trdy_only_in_active_or_drain
#     replaced by assume_rdi_phy_trdy_room_any
# assume_remote_messages_bad_unknown_ends
#     replaced by assume_remote_messages_unknown_ends
# assume_fdi_config_req_bad_unknown_opcode_ends
#     replaced by assume_fdi_config_gap_after_unknown_opcode
# assume_d2d_adapter_remote_requests_anew
#     replaced by nothing, a word may follow an old response
# assume_remote_messages_one_odd_kind_only
# assume_fdi_config_req_one_unknown_opcode
#     replaced by nothing, any number of unknown opcodes may arrive
set strict_forms {assume_rdi_phy_active_only_when_requested
  assume_rdi_phy_trdy_only_in_active_or_drain
  assume_d2d_adapter_remote_requests_anew assume_remote_messages_bad_unknown_ends \
      assume_remote_messages_one_odd_kind_only
  assume_fdi_config_req_one_unknown_opcode assume_fdi_config_req_bad_unknown_opcode_ends}
proc is_strict {p} {
  global strict_forms
  return [expr {[regsub {.*[.:]} $p {}] in $strict_forms}]
}
foreach p [get_property_list -task <embedded> -include {type assume}] {
  if {[is_strict $p]} { assume -disable $p }
}
