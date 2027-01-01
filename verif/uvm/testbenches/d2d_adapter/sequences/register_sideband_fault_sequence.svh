// The PHY reports its sideband faults one after the other. Software reads them,
// and all sides try to write the register, which has to stay unchanged
class register_sideband_fault_sequence extends register_base_sequence;
  localparam int unsigned READS = 2;
  localparam int unsigned REMOTE_ACCESSES = 10;
  localparam int unsigned RESET_CLOCKS_LEAST = 4;
  localparam int unsigned RESET_CLOCKS_MOST = 20;

  // Set by the test
  virtual phy_fault_if phy_fault_vif;

  `uvm_object_utils(register_sideband_fault_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    raise_all();

    // PHY is reset together with the controller, and clears its faults
    clock_reset_vif.apply_controller_reset(
        $urandom_range(RESET_CLOCKS_MOST, RESET_CLOCKS_LEAST));
    settle();
    read_and_write();
    raise_all();
    settle();
  endtask

  local task raise_all();
    sideband_fault_e left[$];
    sideband_fault_e fault = fault.first();
    repeat (fault.num()) begin
      left.push_back(fault);
      fault = fault.next();
    end
    left.shuffle();
    read_and_write();
    foreach (left[i]) begin
      `uvm_info("fault", left[i].name(), UVM_LOW)
      phy_fault_vif.raise(left[i]);
      wait_clocks(SIDEBAND_FAULT_CLOCKS);
      read_and_write();
    end
  endtask

  // Checker compares each read
  local task read_and_write();
    word_t data;
    repeat (READS) begin
      access(0, SIDEBAND_FAULT_REGISTER, data);
      data = $urandom();
      randcase
        2: access(1, SIDEBAND_FAULT_REGISTER, data);
        1: write_any_bytes(p_sequencer.remote_sequencer);
        1: write_any_bytes(p_sequencer.software_sequencer);
      endcase
      access(0, SIDEBAND_FAULT_REGISTER, data);
    end
    access_from_remote(REMOTE_ACCESSES, 1);
  endtask

  local task write_any_bytes(sideband_sequencer side);
    write_over(side, model.find(SIDEBAND_FAULT_REGISTER),
               $urandom_range((1 << BYTES) - 1, 1));
  endtask
endclass
