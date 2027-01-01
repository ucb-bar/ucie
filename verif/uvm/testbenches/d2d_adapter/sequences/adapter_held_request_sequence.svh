// PHY prevents a message of the Adapter from ever leaving, so no answer can
// arrive. The Adapter has to give up in time, or never if software has set no
// timeout
class adapter_held_request_sequence extends adapter_base_sequence;
  typedef enum int {HeldOfferWithoutWake, HeldOfferWithoutCredit, HeldActiveRequest,
                HeldLinkResetRequest, HeldDisableRequest} held_e;

  localparam int unsigned ROUNDS = 3;
  localparam realtime ENDLESS_WAIT = 60us;

  // More than the checkers allow
  localparam int unsigned TIMEOUTS_MOST = 3;

  // Set by the test
  realtime timeout;
  bit holds_offer;
  bit holds_request;

  local realtime held_since;

  `uvm_object_utils(adapter_held_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // Every run holds at least one Link request, whatever the others are
  virtual task body();
    int unsigned request_round = $urandom_range(ROUNDS - 1);
    for (int unsigned i = 0; i < ROUNDS; i++) begin
      held_e held;
      if (!std::randomize(held) with {
            holds_offer -> held inside {HeldOfferWithoutWake,
                                        HeldOfferWithoutCredit};
            i == request_round && !holds_offer ->
                held inside {HeldActiveRequest, HeldLinkResetRequest,
                             HeldDisableRequest};
            holds_request -> held inside {HeldLinkResetRequest, HeldDisableRequest};
          }) `uvm_fatal("randomize", "what is held")
      settle();
      `uvm_info("VendorFieldKindHeld", held.name(), UVM_LOW)
      hold(held);
      held_since = $realtime;
      wait_for_consequence();
      `uvm_info("held_for", $sformatf("%s %0t, timeout %0t, RDI %s",
                                      held.name(), $realtime - held_since,
                                      timeout, status_name(
                                      p_sequencer.rdi_sequencer.link.status)), UVM_LOW)
      let_go();
    end
    settle();
  endtask

  // Wake that has been answered never falls, so it can only be withheld after
  // a reset
  local task hold(held_e held);
    case (held)
      HeldLinkResetRequest, HeldDisableRequest: begin
        spend_credits();
        ask_above(held == HeldLinkResetRequest ? RequestLinkReset
                                            : RequestDisabled);
        return;
      end
      HeldOfferWithoutWake: begin
        p_sequencer.rdi_sequencer.cfg.withholds_wake = 1;
        clock_reset_vif.apply_reset();
      end
      default: begin
        spend_credits(held == HeldActiveRequest);
        take_link_down();
      end
    endcase
    ask_above(RequestActive);
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
  endtask

  // Without a timeout the link has to stay up during the whole wait of this
  // task
  local task wait_for_consequence();
    fork begin
      fork
        wait (p_sequencer.rdi_sequencer.link.status !== StatusActive);
        #(timeout == 0 ? ENDLESS_WAIT : TIMEOUTS_MOST * timeout);
      join_any
      disable fork;
    end join
  endtask

  // Request runs in the background, as its state may never be reached
  local task ask_above(state_request_e goal);
    fork
      begin
        state_status_e reached;
        request_state(goal, reached);
      end
    join_none
  endtask
endclass
