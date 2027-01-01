// The user requests Retrain in Active, which has no effect in this format
class protocol_other_format_sequence extends protocol_corner_sequence;
  localparam int unsigned RETRAINS_ASKED = 4;

  `uvm_object_utils(protocol_other_format_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    super.body();
    repeat (RETRAINS_ASKED) begin
      set_request(UserRequestRetrain, 1);
      #(p_sequencer.cfg.patience());
      settle();
    end
  endtask
endclass
