// Adds the requirement IDs to the message of a failed check
class rule_id_annotator extends uvm_report_catcher;
  `uvm_object_utils(rule_id_annotator)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    string ids;
    if (get_severity() != UVM_ERROR) return THROW;
    ids = protocol_rule_table::describe(get_id());
    if (ids != "") set_message({ids, ": ", get_message()});
    return THROW;
  endfunction
endclass
