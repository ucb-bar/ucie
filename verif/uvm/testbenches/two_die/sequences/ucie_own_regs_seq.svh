// Software of one die that uses its own registers without a pause, while the
// remote accesses others through the mailbox
class ucie_own_regs_seq extends ucie_sw_seq;
  // Word that nothing else uses while the link is up, and one that never
  // changes
  localparam string SCRATCH  = "ts2_idle_count_m0";
  localparam string CONSTANT = "Vendor_Id";

  bit          stop;

  // Longest time for one access
  realtime     limit = 20us;
  int unsigned accesses;
  realtime     slowest;

  `uvm_object_utils(ucie_own_regs_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t scratch, constant;
    read_word(SCRATCH, scratch);
    read_word(CONSTANT, constant);
    while (!stop) begin
      if ($urandom_range(1)) write_and_check();
      else read_and_check(CONSTANT, constant);
    end
    write_word(SCRATCH, scratch);
  endtask

  local task write_and_check();
    uvm_reg_data_t value = {$urandom, $urandom};
    realtime       start = $realtime;
    value &= regs.word(SCRATCH).kept_mask();
    write_word(SCRATCH, value);
    check_time(SCRATCH, start);
    read_and_check(SCRATCH, value);
  endtask

  local task read_and_check(string word, uvm_reg_data_t expected);
    uvm_reg_data_t value;
    realtime       start = $realtime;
    read_word(word, value);
    check_time(word, start);
    if (value != expected)
      `uvm_error("own_regs_data", $sformatf(
        "expected 0x%0h in this die's own %s, actual 0x%0h", expected, word, value))
  endtask

  local function void check_time(string word, realtime start);
    accesses++;
    if ($realtime - start > slowest) slowest = $realtime - start;
    if ($realtime - start > limit)
      `uvm_error("own_regs_time", $sformatf(
        "expected an answer from %s within %0.0f us, it took %0.0f us", word,
        limit / 1us, ($realtime - start) / 1us))
  endfunction
endclass
