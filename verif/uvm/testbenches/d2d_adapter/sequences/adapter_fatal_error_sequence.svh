// Registers report a fatal error. FDI shows it with pl_trainerror, which
// has to stay high until the link has gone through LinkError to Reset
class adapter_fatal_error_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 6;
  localparam int unsigned CLOCKS_MOST = 20;

  // Set by the test
  adapter_register_driver registers;

  `uvm_object_utils(adapter_fatal_error_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      fork
        registers.report_fatal_error($urandom_range(CLOCKS_MOST, 1));
        p_sequencer.fdi_sequencer.link.wait_for_status(StatusLinkError);
      join
    end
    settle();
  endtask
endclass
