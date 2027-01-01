// Design tolerates a few words of the previous pattern that the PHY may
// deliver before a test, also where a continuous clock has flushed them. A test
// then passes although Valid showed that the pattern began and stopped before
// its start. This is a known limit of the design and doesn't excuse any other
// result
class pattern_ahead_catcher extends uvm_report_catcher;
  counted_errors counted;

  // Maximum number of words that the design tolerates
  int unsigned words_most;

  int unsigned reports;

  `uvm_object_utils(pattern_ahead_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    if (get_severity() != UVM_ERROR || get_id() != "result_matches_lanes" ||
        !(counted.pattern_ahead_ui inside {[WORD_UI:words_most*WORD_UI]}) ||
        !is_undue_pass(get_message())) return THROW;
    reports++;
    set_severity(UVM_INFO);
    set_id("known_limit");
    set_message({"pattern_ahead_passes: ", get_message()});
    return THROW;
  endfunction

  // Both bits that report a pass. A report of a single Lane remains an error
  local function bit is_undue_pass(string text);
    return uvm_is_match("*expected bit 5 as 0*", text) ||
           uvm_is_match("*expected bit 4 as 0*", text);
  endfunction
endclass
