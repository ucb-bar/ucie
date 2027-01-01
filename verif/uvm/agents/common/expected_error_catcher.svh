// Demotes the one error that a test provokes to an info. Other errors pass
// unchanged.
class expected_error_catcher extends uvm_report_catcher;
  string expected_id;

  // Several expected rules, of which one is enough
  string expected_ids[$];

  // Rules that the same fault violates as well
  string tolerated_ids[$];

  // Run was stopped early, so errors of its final checks don't count
  bit is_over;

  uvm_event caught;

  `uvm_object_utils(expected_error_catcher)

  function new(string name = "");
    super.new(name);
    caught = new("caught");
  endfunction

  virtual function action_e catch();
    string id = get_id();
    bit is_expected = id inside {expected_id, expected_ids};

    // Test may stop itself with the expected rule
    if (get_severity() != UVM_ERROR &&
        !(is_expected && get_severity() == UVM_FATAL)) return THROW;
    if (!is_over && !is_expected && !(id inside {tolerated_ids})) return THROW;
    set_severity(UVM_INFO);
    set_id(is_over ? "after_the_end" : "expected_error");
    set_message({id, ": ", get_message()});
    if (is_expected) caught.trigger();
    return THROW;
  endfunction
endclass
