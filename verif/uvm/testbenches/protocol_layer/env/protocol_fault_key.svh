// Random numbers of a fault run depend on this key. A fault that gets a new
// name keeps its key here, so the same seed still gives the same run
function automatic string protocol_fault_key(string fault_name);
  string key = fault_name.toupper();
  case (fault_name)
    "fault_answers_stall_unrequested": return "ANSWERS_STALL_UNASKED";
    "fault_disables_unrequested": return "DISABLES_UNASKED";
    "fault_drops_link_error": return "DROPS_LINKERROR";
    "fault_ends_link_error_early": return "ENDS_LINKERROR_EARLY";
    "fault_forgets_unrequested_reset": return "FORGETS_UNASKED_RESET";
    "fault_hides_exit_request": return "HIDES_WAY_DOWN";
    "fault_hides_link_error": return "HIDES_LINKERROR";
    "fault_offers_again_in_link_error": return "OFFERS_AGAIN_IN_LINKERROR";
    "fault_offers_without_link_error": return "OFFERS_WITHOUT_LINKERROR";
    "fault_opens_receiver_unrequested": return "OPENS_RECEIVER_UNASKED";
    "fault_raises_link_error": return "RAISES_LINKERROR";
    "fault_repeats_word_after_link_error": return "REPEATS_WORD_AFTER_LINKERROR";
    "fault_repeats_word_after_link_reset": return "REPEATS_WORD_AFTER_LINKRESET";
    "fault_reports_stall_without_cause": return "MAKES_UP_STALL_STATUS";
    "fault_requests_alone": return "ASKS_ALONE";
    "fault_requests_out_of_reset": return "ASKS_OUT_OF_RESET";
    "fault_requests_sleep": return "ASKS_FOR_SLEEP";
    "fault_requests_without_nop": return "ASKS_WITHOUT_NOP";
    "fault_sends_old_word_after_link_error": return "SENDS_OLD_WORD_AFTER_LINKERROR";
    "fault_sends_old_word_after_link_reset": return "SENDS_OLD_WORD_AFTER_LINKRESET";
    "fault_sends_withdrawn_word": return "SENDS_WORD_TAKEN_BACK";
    "fault_withdraws_offer": return "TAKES_BACK_OFFER";
    "fault_withholds_words_up": return "KEEPS_BACK_WORDS_UP";
    default: ;
  endcase
  if (fault_name.len() > 6 && fault_name.substr(0, 5) == "fault_")
    key = key.substr(6, key.len() - 1);
  return key;
endfunction
