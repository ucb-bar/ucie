// Writes some bytes of each harmless register, one write at a time, over the
// bus, from the remote or from the Protocol Layer
class register_byte_enable_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 4;

  `uvm_object_utils(register_byte_enable_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    uvm_reg registers[$];
    settle();
    model.get_registers(registers);
    repeat (ROUNDS) begin
      registers.shuffle();
      foreach (registers[i]) begin
        link_register register;
        if ($cast(register, registers[i]) && register.is_harmless)
          write_some_bytes(register);
      end
    end
    settle();
  endtask

  local task write_some_bytes(link_register register);
    bit [register_bus_types_pkg::DATA_BITS-1:0] data = $urandom();
    bit [BYTES-1:0] enables = $urandom_range((1 << BYTES) - 2, 1);
    access(1, register.get_address(), data);
    data = $urandom();
    randcase
      1: access(1, register.get_address(), data, enables);
      1: write_over(p_sequencer.remote_sequencer, register, enables);
      1: write_over(p_sequencer.software_sequencer, register, enables);
    endcase
    access(0, register.get_address(), data);
  endtask
endclass
