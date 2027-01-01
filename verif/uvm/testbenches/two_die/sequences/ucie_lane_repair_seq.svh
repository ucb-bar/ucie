// Requests the repair of one Lane, or a fault on it, in the next retrain of the
// link. Until then only the two status bits change.
class ucie_lane_repair_seq extends ucie_sw_seq;
  localparam string TEST_CTRL = "rlt_ctrl_1_0";
  localparam string TEST_STS  = "runtime_link_test_busy";

  // Number of reads until the status has followed the write
  localparam int    POLLS     = 16;

  int lane;

  // Set for a fault instead of a repair
  bit stuck;

  // Removes the request of an earlier use from the register
  bit clear;

  `uvm_object_utils(ucie_lane_repair_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t word, start = 1, busy = 0;
    read_word(TEST_CTRL, word);
    word = regs.word(TEST_CTRL).insert(word, "module0_lane_repair_id", lane);
    word = regs.word(TEST_CTRL).insert(word, "inject_stuck_at", stuck);
    word = regs.word(TEST_CTRL).insert(word, "apply_module0_lane_repair",
                                       !clear);
    word = regs.word(TEST_CTRL).insert(word, "runtime_link_test_start",
                                       !clear);
    write_word(TEST_CTRL, word);
    if (clear) return;
    for (int i = 0; i < POLLS && (start || !busy); i++) begin
      read_field(TEST_CTRL, "runtime_link_test_start", start);
      read_field(TEST_STS, TEST_STS, busy);
    end
    if (start || !busy)
      `uvm_error("link_test_start", $sformatf(
        "expected the start bit at 0 and busy at 1 on %s, actual %b and %b",
        log.get_name(), start, busy))
  endtask
endclass
