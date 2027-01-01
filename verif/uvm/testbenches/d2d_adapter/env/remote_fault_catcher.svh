// Suppresses the errors of a remote that violates a rule on purpose. A
// violation by the design is still an error
class remote_fault_catcher extends expected_error_catcher;
  `uvm_object_utils(remote_fault_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    sideband_direction_e direction = SidebandDirectionFromRemote;
    string sender = direction.name();
    if (get_message().substr(0, sender.len() - 1) != sender) return THROW;
    return super.catch();
  endfunction
endclass
