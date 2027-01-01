// Software holds the reset of the link for longer than a register access may
// wait. The remote continues its accesses, as it can't detect the reset
class adapter_held_reset_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 3;
  localparam int unsigned TIMEOUTS_LEAST = 2;
  localparam int unsigned TIMEOUTS_MOST = 4;

  // Set by the test
  int unsigned timeout_cycles;
  bit may_write;

  local bit is_held;

  `uvm_object_utils(adapter_held_reset_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      is_held = 1;
      fork
        begin
          reset_link(timeout_cycles * $urandom_range(TIMEOUTS_MOST,
                                                     TIMEOUTS_LEAST));
          is_held = 0;
        end
        while (is_held) use_registers();
      join
    end
    settle();
  endtask

  local task use_registers();
    sideband_register_sequence traffic =
        sideband_register_sequence::type_id::create("traffic");
    if (!traffic.randomize()) `uvm_fatal("randomize", "register accesses")
    traffic.only_reads = !may_write;
    traffic.only_near_offsets = $urandom_range(1);
    traffic.start(p_sequencer.remote_sequencer, this);
  endtask
endclass
