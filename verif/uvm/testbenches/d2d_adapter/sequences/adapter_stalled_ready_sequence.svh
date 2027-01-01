// PHY takes RDI out of Active under traffic, while FDI is stalled for it
class adapter_stalled_ready_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 40;
  localparam int unsigned REST_CLOCKS = 100;

  `uvm_object_utils(adapter_stalled_ready_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      state_status_e reached;
      fork
        if ($urandom_range(1)) exchange_words();
      join_none
      #($urandom_range(REST_CLOCKS) * 1ns);
      leave_active();
      wait (p_sequencer.rdi_sequencer.link.status !== StatusActive);
      request_state(RequestActive, reached);
    end
    settle();
  endtask

  local task leave_active();
    state_status_e target;
    if (!std::randomize(target) with {
          target dist {StatusRetrain := 3, StatusLinkReset := 1,
                       StatusDisabled := 1};
        }) `uvm_fatal("randomize", "way out of Active")
    command_phy(target);
  endtask
endclass
