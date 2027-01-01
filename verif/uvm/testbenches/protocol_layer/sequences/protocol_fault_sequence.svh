// Creates every kind of traffic, one after the other, until a fault had an
// effect
class protocol_fault_sequence extends protocol_base_sequence;
  // Longer than any round trip between the clocks
  localparam int unsigned LONG_STALL = 400;

  `uvm_object_utils(protocol_fault_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    int unsigned usual_end = p_sequencer.fdi_sequencer.cfg.ends_itself_percent;
    protocol_base_sequence parts[$] = '{
        protocol_stall_sequence::type_id::create("stalls"),
        protocol_error_sequence::type_id::create("errors"),
        protocol_state_moves_sequence::type_id::create("moves"),
        protocol_handshake_sequence::type_id::create("handshakes")};

    // User has no request yet, and the block still has to request Active
    #(2 * p_sequencer.cfg.patience());
    parts.shuffle();
    foreach (parts[i]) begin
      if (!parts[i].randomize()) `uvm_fatal("randomize", parts[i].get_name())
      parts[i].start(p_sequencer, this);
    end

    // Only the user requests the state here, so the request pin has to work and
    // stay asserted as long as the user's request. No other event ends the
    // state.
    p_sequencer.fdi_sequencer.cfg.ends_itself_percent = 0;
    set_request(UserRequestActive, 0);
    set_request(UserRequestRetrain, 1);
    wait_for_status(StatusRetrain);
    set_request(UserRequestRetrain, 0);
    settle();
    set_request(UserRequestActive, 0);
    set_request(UserRequestLinkError, 1);
    wait_for_status(StatusLinkError);
    #(2 * p_sequencer.cfg.patience());
    set_request(UserRequestLinkError, 0);
    p_sequencer.fdi_sequencer.cfg.ends_itself_percent = usual_end;
    settle();
    hold_stall(LONG_STALL);
    settle();

    // No error follows, as its report could hide a missing report
    set_enables('1);
    give_word(1);
    #(2 * p_sequencer.cfg.patience());

    // An earlier Retrain may have ended early for another reason. This one only
    // ends with the block's own request.
    command_adapter(StatusRetrain);
    #(2 * p_sequencer.cfg.patience());
  endtask
endclass
