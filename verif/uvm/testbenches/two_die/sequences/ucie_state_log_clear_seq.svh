// Checks that the chip reset clears the state record of a die, sticky or not.
// The chip reset is the domain reset.
class ucie_state_log_clear_seq extends ucie_state_log_seq;
  // Record before the reset
  record_t had;

  `uvm_object_utils(ucie_state_log_clear_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    ucie_clock_seq clocks = ucie_clock_seq::type_id::create("clocks");
    run_step(clocks);
    write_word("ucieRst", 0);
    read_record();
    `uvm_info("state_log_value", $sformatf(
      "%s read %s before a domain reset and %s after", log.get_name(),
      text(had), text(states)), UVM_LOW)
    if (had == '0)
      `uvm_error("domain_reset_case", {log.get_name(),
        " had an empty record, so the domain reset isn't tested"})
    if (states != '0)
      `uvm_error("state_log_cleared", $sformatf(
        "expected an empty record in %s after a domain reset, actual %s",
        log.get_name(), text(states)))
  endtask
endclass
