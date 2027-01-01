// PHY ends the stall long before it takes RDI out of Active, or it stays in
// Active. In many rounds FDI isn't in Active yet
class adapter_early_release_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 20;

  // Clocks from RDI in Active until the PHY starts to leave it
  localparam int unsigned HANDSHAKE_CLOCKS = 60;

  localparam int unsigned REST_CLOCKS = 200;

  // LinkReset is the only state that RDI may leave again in the next clock
  bit goes_to_linkreset;

  `uvm_object_utils(adapter_early_release_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    settle();
    repeat (ROUNDS) begin
      if ($urandom_range(1)) take_link_down();
      fork
        ask_for_active();
        begin
          rdi.wait_for_status(StatusActive);
          #($urandom_range(HANDSHAKE_CLOCKS) * 1ns);
          leave_active();
          wait (rdi.status !== StatusActive);
        end
      join
      #($urandom_range(REST_CLOCKS) * 1ns);
    end
    settle();
  endtask

  local task leave_active();
    state_status_e target;
    if (!std::randomize(target) with {
          target inside {StatusRetrain, StatusLinkReset, StatusDisabled};
        }) `uvm_fatal("randomize", "way out of Active")
    if (goes_to_linkreset) target = StatusLinkReset;
    command_phy(target);
  endtask

  local task ask_for_active();
    state_status_e reached;
    request_state(RequestActive, reached);
  endtask
endclass
