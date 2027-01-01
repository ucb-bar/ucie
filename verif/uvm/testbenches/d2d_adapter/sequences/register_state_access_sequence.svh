// Remote uses registers while the link trains again out of LinkReset or
// Disabled, and the Protocol Layer uses them after a refusal of a power
// management state
class register_state_access_sequence extends register_base_sequence;
  localparam int unsigned LINKS = 12;
  localparam int unsigned ACCESSES_MOST = 6;

  `uvm_object_utils(register_state_access_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (LINKS) begin
      settle();
      access_in_refusal($urandom_range(1) ? RequestL1 : RequestL2);
      settle();
      access_in_training($urandom_range(1) ? StatusLinkReset
                                           : StatusDisabled);
    end
    settle();
  endtask

  // Training continues once all of them are answered
  local task access_in_training(state_status_e way_down);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    phy.holds_training = 1;
    command_phy(way_down);
    p_sequencer.rdi_sequencer.link.wait_for_training();
    access_from_remote($urandom_range(ACCESSES_MOST, 1), 0);
    phy.holds_training = 0;
  endtask

  local task access_in_refusal(state_request_e sleep);
    state_status_e reached;
    request_state(sleep, reached);
    if (reached == StatusActivePmnak)
      access_over(p_sequencer.software_sequencer, $urandom_range(ACCESSES_MOST, 1), 0);
  endtask
endclass
