// State in which the remote sends its own requests while it responds to those
// of the design. The two roles don't wait for each other
virtual class remote_exchange_state extends remote_state;

  // One handshake may complete the state regardless of other pending requests
  protected bit is_settled;

  local bit has_requested;
  local bit has_answered;

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
  endfunction

  protected pure virtual task run_requester();
  protected pure virtual task run_responder();
  protected pure virtual function training_state_e next_state();

  virtual task run(output training_state_e next);
    has_failed = 0;
    is_settled = 0;
    has_requested = 0;
    has_answered = 0;
    enter();

    // Enclosing fork protects the other threads of the caller from disable
    // fork
    fork
      begin
        fork
          begin
            run_requester();
            has_requested = 1;
          end
          begin
            run_responder();
            has_answered = 1;
          end
        join_none
        wait (has_failed || is_settled || has_requested && has_answered);
        disable fork;
      end
    join
    next = has_failed ? StateTrainError : next_state();
  endtask

  // Next state is known, so the other role stops immediately
  protected task settle();
    is_settled = 1;
    wait (0);
  endtask

  // After an error the role waits here until the state ends
  protected task abandon_handshake(string reason);
    #(choices.wait_limit_after_loss);
    fail(reason);
    wait (0);
  endtask
endclass
