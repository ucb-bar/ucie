// Refused reads leave before the registers have answered the others. So a later
// read may use an earlier free slot, and the round robin of the Adapter returns
// to that slot. Reads of the Protocol Layer restart the round, so only some
// bursts run in parallel with them
class adapter_register_burst_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 300;
  localparam int unsigned OFFSET_MOST = 16;

  // Set by the test
  register_target_driver registers;

  `uvm_object_utils(adapter_register_burst_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      register_burst_sequence burst =
          register_burst_sequence::type_id::create("burst");
      register_burst_sequence other =
          register_burst_sequence::type_id::create("other");
      burst.refused_percent = $urandom_range(95, 5);
      registers.delay.set_range(0, $urandom_range(6));
      p_sequencer.rdi_sequencer.cfg.gap_delay.set_range(0, $urandom_range(1));
      fork
        begin
          wait_clocks($urandom_range(OFFSET_MOST));
          burst.start(p_sequencer.remote_sequencer, this);
        end
        if ($urandom_range(3) == 0) begin
          wait_clocks($urandom_range(OFFSET_MOST));
          other.start(p_sequencer.software_sequencer, this);
        end
      join
    end
    settle();
  endtask
endclass
