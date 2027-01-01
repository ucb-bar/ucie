// Requirements that this testbench checks. Their IDs keep the capitals of
// the requirement list. CONTRACT stands for a guarantee of this block alone,
// and PORTS for a property of its ports.
typedef enum int {
  CONTRACT,
  PORTS,
  PROT_FMT_004, PROT_FMT_011, PROT_FMT_036,
  PROT_XFER_003,
  PROT_STATE_001, PROT_STATE_002,
  PROT_ERR_001, PROT_ERR_002,
  FDI_PIN_008, FDI_PIN_033, FDI_PIN_034, FDI_PIN_049, FDI_PIN_050,
  FDI_RST_004, FDI_RST_005,
  FDI_XFER_004, FDI_XFER_005, FDI_XFER_009, FDI_XFER_010, FDI_XFER_012,
  FDI_XFER_018, FDI_XFER_020, FDI_XFER_021, FDI_XFER_022, FDI_XFER_023,
  FDI_XFER_024, FDI_XFER_032, FDI_XFER_033, FDI_XFER_034, FDI_XFER_035,
  FDI_STALL_001, FDI_STALL_002, FDI_STALL_007, FDI_STALL_008, FDI_STALL_010,
  FDI_STALL_013, FDI_STALL_014, FDI_STALL_016, FDI_STALL_017, FDI_STALL_020,
  FDI_STALL_021,
  FDI_WAKE_006, FDI_WAKE_009, FDI_WAKE_010, FDI_WAKE_012, FDI_WAKE_020,
  FDI_WAKE_021, FDI_WAKE_022, FDI_WAKE_025, FDI_WAKE_030, FDI_WAKE_031,
  FDI_WAKE_033,
  FDI_RXACT_003, FDI_RXACT_004, FDI_RXACT_007, FDI_RXACT_008, FDI_RXACT_009,
  FDI_RXACT_011, FDI_RXACT_013, FDI_RXACT_014, FDI_RXACT_016,
  FDI_INIT_012, FDI_INIT_013, FDI_INIT_028,
  FDI_STATE_048, FDI_STATE_049, FDI_STATE_067, FDI_STATE_071, FDI_STATE_081,
  FDI_STATE_093, FDI_STATE_100, FDI_STATE_128,
  FDI_PM_010, FDI_PM_020, FDI_PM_022,
  FDI_ERR_002, FDI_ERR_014, FDI_ERR_022, FDI_ERR_034, FDI_ERR_035, FDI_ERR_039,
  FDI_ERR_052,
  FDI_CFG_056, FDI_CFG_075, FDI_CFG_086
} rule_id_e;

typedef rule_id_e rule_ids_t[$];

// Requirements of each check, indexed by message ID. The shared checks of
// the Adapter's side check the model and are not listed.
class protocol_rule_table;
  local static const rule_ids_t WORD_LAYOUT = '{
      PROT_FMT_011, PROT_FMT_036, FDI_XFER_032, FDI_XFER_033, FDI_XFER_034,
      FDI_XFER_035};

  static function rule_ids_t find(string check);
    case (check)
      "fdi_layer_request_defined":          return '{FDI_PIN_033, FDI_PIN_034};
      "fdi_layer_reset_request_from_nop":   return '{FDI_STATE_048};
      "fdi_layer_pmnak_answered_with_active":           return '{FDI_PM_020};
      "fdi_layer_stall_acknowledge_rise_after_request":
        return '{FDI_STALL_013, FDI_STALL_020, FDI_STALL_021};
      "fdi_layer_stall_acknowledge_fall_after_request":   return '{FDI_STALL_016, FDI_STALL_021};
      "fdi_layer_stall_stops_data":
        return '{FDI_STALL_002, FDI_STALL_008, FDI_STALL_014, FDI_STALL_017};
      "fdi_layer_flit_without_bubble":      return '{FDI_XFER_022, FDI_STALL_014};
      "fdi_layer_wake_request_rise_without_acknowledge":
        return '{FDI_WAKE_012, FDI_WAKE_022};
      "fdi_layer_wake_request_fall_after_acknowledge":
        return '{FDI_WAKE_012, FDI_WAKE_022, FDI_WAKE_025};
      "fdi_layer_wake_with_request":        return '{FDI_WAKE_020, FDI_INIT_013};
      "fdi_layer_wake_with_link_error":      return '{FDI_WAKE_021};
      "fdi_layer_clock_acknowledge_rise_after_request":
        return '{FDI_WAKE_006, FDI_WAKE_009, FDI_WAKE_010, FDI_WAKE_031};
      "fdi_layer_clock_acknowledge_fall_after_request":
        return '{FDI_WAKE_006, FDI_WAKE_009, FDI_WAKE_033};
      "fdi_layer_no_data_in_reset":         return '{FDI_XFER_004, FDI_XFER_005};
      "fdi_layer_data_ends_with_active":    return '{FDI_STATE_100, FDI_RXACT_008};
      "fdi_layer_pins_low_out_of_reset":
        return '{FDI_RST_004, FDI_RST_005, FDI_STALL_010};
      "fdi_receiver_status_rise":
        return '{FDI_RXACT_003, FDI_RXACT_011, FDI_RXACT_013};
      "fdi_receiver_status_fall":     return '{FDI_RXACT_003, FDI_RXACT_016};
      "fdi_format_stream_down_legal":
        return '{FDI_XFER_009, FDI_XFER_010, PROT_FMT_004, FDI_PIN_008};

      "protocol_request_nop_shown_in_reset":  return '{FDI_STATE_049, FDI_STATE_128};
      "protocol_request_reset_request_permitted":   return '{FDI_STATE_048};
      "protocol_request_active_requested_when_present":
        return '{FDI_INIT_012, PROT_STATE_001};
      "protocol_request_active_requested_for_user":     return '{FDI_STATE_128};
      "protocol_request_active_has_cause":    return '{FDI_INIT_028};
      "protocol_request_retrain_ends_with_nop",
      "protocol_request_retrain_ends_with_active":  return '{FDI_STATE_071};
      "protocol_request_retrain_only_in_raw_format": return '{FDI_STATE_067};
      "protocol_request_user_exit_forwarded":      return '{PROT_STATE_002};
      "protocol_request_no_power_management_requested": return '{FDI_PM_010};
      "protocol_request_pmnak_ends_with_active":    return '{FDI_PM_020};

      "protocol_error_link_error_forwarded":          return '{FDI_ERR_022};
      "protocol_error_link_error_held",
      "protocol_error_link_error_shown_while_requested": return '{FDI_ERR_052};
      "protocol_error_bad_packet_ends_in_link_error",
      "protocol_error_bad_header_ends_in_link_error_immediately":
        return '{FDI_ERR_002, FDI_CFG_075};
      "protocol_error_no_credit_returned":        return '{FDI_CFG_086, FDI_CFG_056};

      "protocol_handshake_stall_answered":            return '{FDI_STALL_007};
      "protocol_handshake_clock_request_answered":    return '{FDI_WAKE_030};
      "protocol_handshake_receiver_opens_eventually": return '{FDI_RXACT_007};
      "protocol_handshake_receiver_closes_eventually":  return '{FDI_RXACT_016};

      "protocol_report_correctable_reported",
      "protocol_report_correctable_reported_eventually":
        return '{FDI_ERR_034, FDI_ERR_035};
      "protocol_report_correctable_counted_once",
      "protocol_report_correctable_report_ends":   return '{FDI_ERR_014};
      "protocol_report_uncorrectable_reported",
      "protocol_report_uncorrectable_reported_eventually":
        return '{PROT_ERR_001};
      "protocol_report_nonfatal_reported":         return '{FDI_ERR_039, FDI_ERR_014};
      "protocol_report_fatal_reported":            return '{PROT_ERR_002};
      "protocol_report_negotiated_protocol_held":             return '{FDI_PIN_049, FDI_PIN_050};
      "protocol_report_status_shown",
      "protocol_report_stall_shown",
      "protocol_report_stall_has_cause":         return '{PORTS};

      "protocol_word_down_correct":
        return {PROT_XFER_003, FDI_XFER_012, WORD_LAYOUT};
      "protocol_word_accepted_as_it_transfers":    return '{PROT_XFER_003};
      "protocol_word_down_transfers_eventually":
        return '{FDI_XFER_021, FDI_RXACT_009};
      "protocol_word_up_correct":
        return {FDI_XFER_018, FDI_XFER_023, FDI_XFER_024, WORD_LAYOUT};
      "protocol_word_up_all_delivered":
        return '{FDI_XFER_018, FDI_XFER_023, FDI_PM_022, FDI_RXACT_004};
      "protocol_word_up_before_active":
        return '{FDI_RXACT_014, FDI_RXACT_004};
      "protocol_word_down_fresh_after_link_reset",
      "protocol_word_up_fresh_after_link_reset": return '{FDI_STATE_081};
      "protocol_word_down_fresh_after_disabled",
      "protocol_word_up_fresh_after_disabled":  return '{FDI_STATE_093};
      "protocol_word_down_fresh_after_link_error",
      "protocol_word_up_fresh_after_link_error": return '{FDI_STATE_100};

      "protocol_reset_control_low_out_of_reset":
        return '{FDI_RST_004, FDI_STALL_010};
      "protocol_reset_word_low_out_of_reset":     return '{FDI_RST_004};
      "protocol_offer_word_held":                 return '{FDI_XFER_020};
      "protocol_offer_held_until_accepted":                return '{FDI_XFER_022};
      "protocol_offer_ends_with_active":    return '{FDI_RXACT_008};
      "protocol_offer_no_new_word_in_stall":      return '{FDI_STALL_001};
      default:
        return check.substr(0, 8) == "protocol_" ? '{CONTRACT} : '{};
    endcase
  endfunction

  static function string describe(string check);
    rule_ids_t ids = find(check);
    foreach (ids[i])
      describe = {describe, i == 0 ? "" : ", ", spell(ids[i])};
  endfunction

  // Returns the form used in the requirement list
  local static function string spell(rule_id_e id);
    spell = id.name();
    for (int i = 0; i < spell.len(); i++)
      if (spell[i] == "_") spell[i] = "-";
  endfunction
endclass
