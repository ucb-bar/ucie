// Planted fault for the checkers of this testbench. The test passes the same
// object to all of them, and only the checker that the fault belongs to applies
// it
class register_fault extends uvm_object;
  register_fault_e kind;

  // Bit that RegisterFaultHidesLog leaves out
  link_status_rule_e hidden;

  // Number of times that the fault could have been detected
  int unsigned moments;

  `uvm_object_utils(register_fault)

  function new(string name = "");
    super.new(name);
  endfunction
endclass
