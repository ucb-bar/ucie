// Demotes reports about intentional rule violations of the testbench to notes.
// Only reports of one rule with a matching text are demoted, and only from one
// component if the test names it
class expected_fault_catcher extends uvm_report_catcher;
  string rule_id;
  string text_pattern;
  string place_pattern;
  int unsigned uses;

  local static expected_fault_catcher all[$];

  `uvm_object_utils(expected_fault_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  static function void allow(string rule_id, string text_pattern,
                             string place_pattern = "*");

    // UVM reports a warning for two catchers with the same name
    expected_fault_catcher catcher =
        new($sformatf("allows_%s_%0d", rule_id, all.size()));
    catcher.rule_id = rule_id;
    catcher.text_pattern = {text_pattern, "*"};
    catcher.place_pattern = place_pattern;
    uvm_report_cb::add(null, catcher);
    all.push_back(catcher);
  endfunction

  static function void list_uses(ref string lines[$]);
    foreach (all[i])
      lines.push_back($sformatf("%0d times %s with %s", all[i].uses,
                                all[i].rule_id, all[i].text_pattern));
  endfunction

  virtual function action_e catch();
    string text = get_message();
    uvm_report_object place = get_client();
    if (get_severity() != UVM_ERROR || get_id() != rule_id ||
        !uvm_is_match(text_pattern, text) ||
        !uvm_is_match(place_pattern, place.get_full_name())) return THROW;
    uses++;
    set_severity(UVM_INFO);
    set_id("testbench_error");
    set_message({rule_id, " ", text});
    return THROW;
  endfunction
endclass
