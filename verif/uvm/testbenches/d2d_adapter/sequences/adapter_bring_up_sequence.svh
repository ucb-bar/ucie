// Brings the link up repeatedly, each time after another kind of exit, without
// other traffic
class adapter_bring_up_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 8;

  `uvm_object_utils(adapter_bring_up_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    state_status_e reached;
    repeat (ROUNDS) begin
      request_state(RequestActive, reached);
      exchange_words();
      randcase
        1: request_state(RequestRetrain, reached);
        1: request_state(RequestLinkReset, reached);
        1: request_state(RequestDisabled, reached);
        1: command_phy(StatusLinkError);
        1: command_phy(StatusRetrain);
      endcase
    end
    settle();
  endtask
endclass
