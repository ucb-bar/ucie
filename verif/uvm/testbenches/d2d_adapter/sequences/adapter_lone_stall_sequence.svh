// The PHY stalls RDI and stays in Active, repeatedly and under traffic. An
// Adapter that waits for a state change of the PHY would never send again
class adapter_lone_stall_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 40;
  localparam int unsigned REST_CLOCKS = 100;

  `uvm_object_utils(adapter_lone_stall_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    bit is_over;
    settle();
    repeat (ROUNDS) begin
      fork
        if ($urandom_range(1)) exchange_words();
      join_none
      #($urandom_range(REST_CLOCKS) * 1ns);
      stall_only();
      wait_for_stall_end(is_over);

      // Checkers report at the end of the run which events are missing
      if (!is_over) return;
    end
    settle();
  endtask

  protected task stall_only();
    layer_stall_sequence stall = layer_stall_sequence::type_id::create("stall");
    stall.start(p_sequencer.rdi_sequencer, this);
  endtask

  // Ends once neither side is stalled any more, or after a time limit
  protected task wait_for_stall_end(output bit is_over);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    bit has_ended;
    fork begin
      fork
        begin
          wait ((!rdi.is_leaving || rdi.has_stall_ended) &&
                (!fdi.is_leaving || fdi.has_stall_ended));
          has_ended = 1;
        end
        #QUIET_TIME;
      join_any
      disable fork;
    end join
    is_over = has_ended;
  endtask
endclass
