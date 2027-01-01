// Compares the bytes that entered the link on one side with those that left it
// on the other side, in order
class byte_stream_checker extends uvm_component;
  string rule_id;

  // Number of bytes that may arrive before their word counts as sent. The PHY
  // may transmit the stable data that the Adapter offers before the PHY accepts
  // it
  int unsigned most_early;

  int unsigned bytes_compared;

  local byte unsigned expected[$];
  local byte unsigned early[$];
  local bit has_failed;

  `uvm_component_utils(byte_stream_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void add_expected(byte unsigned bytes[$]);
    expected = {expected, bytes};
    compare();
  endfunction

  function void add_actual(byte unsigned bytes[$]);
    early = {early, bytes};
    compare();
    if (early.size() > most_early && !has_failed)
      report_difference($sformatf("expected no more data, actual %02h",
                                  early[most_early]));
  endfunction

  // After the first difference every later byte would also differ
  local function void compare();
    if (!has_failed && expected.size() > 0 && early.size() > 0)
      judging_log::note(get_name());
    while (!has_failed && expected.size() > 0 && early.size() > 0) begin
      byte unsigned wanted = expected.pop_front();
      byte unsigned actual = early.pop_front();
      if (wanted != actual)
        report_difference($sformatf("byte %0d, expected %02h, actual %02h",
                                    bytes_compared, wanted, actual));
      bytes_compared++;
    end
  endfunction

  local function void report_difference(string difference);
    has_failed = 1;
    `uvm_error(rule_id, {get_name(), " ", difference})
  endfunction

  // Data in transmission when a link is lost doesn't arrive
  function void forget();
    expected.delete();
    early.delete();
    has_failed = 0;
  endfunction

  function bit is_empty();
    return expected.size() == 0 && early.size() == 0;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (!is_empty() && !has_failed)
      `uvm_error(rule_id, $sformatf(
          "%s expected as many bytes out as in, actual %0d missing %0d extra",
          get_name(), expected.size(), early.size()))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("bytes_transferred", $sformatf("%s compared %0d", get_name(),
                                 bytes_compared), UVM_LOW)
  endfunction
endclass
