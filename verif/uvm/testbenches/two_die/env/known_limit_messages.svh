// Required messages of the errors of a known limit, as another error with the
// same ID is a new problem. A limit without a line here accepts any message.
class known_limit_messages;
  localparam string DETECTOR = "clock_detector_accepts_missing_edges";
  localparam string FIRST    = "clock_detector_misses_first_pattern";
  localparam string CREDITS  = "tilelink_engine_loses_credits";

  static function bit fits(string limit, string id, string message);
    string pattern = pattern_of({limit, " ", id});
    if (pattern == "") return !(limit inside {DETECTOR, FIRST, CREDITS});
    return uvm_re_match({"/", pattern, "/"}, message) == 0;
  endfunction

  local static function string pattern_of(string key);
    case (key)
      "clock_detector_accepts_missing_edges init_errors_step":
        return {"expected die_[ab] to get to LtsmStateRepairClk and no furthe",
                "r with one wrong UI in (48|96|392) on clock out of die_[ab] ",
                "in LtsmStateRepairClk$"};
      "clock_detector_accepts_missing_edges link_in_vain":
        return {"expected no link with one wrong UI in (48|96|392) on clock o",
                "ut of die_[ab] in LtsmStateRepairClk$"};
      "clock_detector_accepts_missing_edges not_both_failed":
        return {"expected both dies in TRAINERROR with one wrong UI in (48|96",
                "|392) on clock out of die_[ab] in LtsmStateRepairClk, they a",
                "re in LtsmStateActive and LtsmStateActive$"};
      "clock_detector_misses_first_pattern link_down":
        return {"die_[ab]_log did not bring the link up in 100 us, it stopped",
                " in LtsmStateTrainError$"};
      "clock_detector_misses_first_pattern link_not_up":
        return {"expected the link up with 16 good patterns in a row on (cloc",
                "k|track) out of die_[ab] in LtsmStateRepairClk, the dies are",
                " in LtsmStateTrainError and LtsmStateTrainError$"};
      "tilelink_engine_loses_credits answer_taken_in_time":
        return {"expected die_[ab] to take (an answer|a request) within 10 us",
                " on a link that is up$"};
      "tilelink_engine_loses_credits request_taken_in_time":
        return {"expected die_[ab] to take a request within 10 us on a link t",
                "hat is up$|expected die_[ab] to take (an answer|a request) w",
                "ithin 10 us on a link that is up$"};
      default: return "";
    endcase
  endfunction
endclass
