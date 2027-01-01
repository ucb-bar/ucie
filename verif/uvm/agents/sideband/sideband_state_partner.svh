// Models one state machine of the remote as far as its messages show it. The
// PHY and the Adapter share the entry to Active, with different messages.
virtual class sideband_state_partner extends uvm_object;
  typedef struct {
    sideband_msg_e message;
    bit [15:0]         message_info;
    bit [63:0]         data;
    int unsigned       generation;
    int unsigned       ended_exchanges;
  } planned_message_s;

  // Messages that the remote sequence has to send
  mailbox #(planned_message_s) planned;

  // Messages of the Active handshake, set by the derived class
  protected sideband_msg_e active_request;
  protected sideband_msg_e active_response;

  protected bit wants_active;
  protected bit request_is_open;
  protected bit active_request_planned;
  protected bit active_request_sent;
  protected bit response_planned;
  protected bit response_sent;
  protected bit response_received;

  // Incremented with each change of the link, so a response from before the
  // change isn't sent after it
  protected int unsigned generation;
  protected int unsigned ended_exchanges;

  function new(string name = "");
    super.new(name);
    planned = new();
  endfunction

  pure virtual function void observe(sideband_packet packet);

  // Whether a planned message has become obsolete
  pure virtual function bit is_stale(planned_message_s message);

  // Called when a planned message is passed to the driver, where it may wait
  // for the clock handshake or for a credit
  virtual function void note_start(sideband_msg_e message);
  endfunction

  // Called when a planned message has been sent. The monitor reports the same
  // packet, but possibly after the next decision.
  virtual function void note_departure(sideband_msg_e message);
    if (message == active_response) response_planned = 0;
  endfunction

  function void link_lost();
    wants_active = 0;
    request_is_open = 0;
    active_request_planned = 0;
    active_request_sent = 0;
    response_planned = 0;
    response_sent = 0;
    response_received = 0;
    generation++;
  endfunction

  // Requests from before a new link initialization get no response
  virtual function void restart();
    ended_exchanges++;
    link_lost();
  endfunction

  function bit is_in_active();
    return response_sent && response_received;
  endfunction

  task wait_for_active();
    wait (response_sent && response_received);
  endtask

  // Returns once one of the two responses was sent or received. The other one
  // may still follow.
  task wait_for_first_answer();
    wait (response_sent || response_received);
  endtask

  task wait_for_exit();
    wait (!response_sent || !response_received);
  endtask

  protected virtual function void plan(sideband_msg_e message,
                                       bit [15:0] message_info = 0,
                                       bit [63:0] data = 0);
    planned_message_s next;
    next.message = message;
    next.message_info = message_info;
    next.data = data;
    next.generation = generation;
    next.ended_exchanges = ended_exchanges;
    void'(planned.try_put(next));
  endfunction

  // Both dies send a request and a response, in any order. The remote only
  // responds once its own side needs Active. A request that is repeated until
  // then still gets a single response.
  protected function void plan_active_entry();
    if (!wants_active) return;
    if (!active_request_planned) begin
      active_request_planned = 1;
      plan(active_request);
    end
    if (request_is_open && may_answer_active()) begin
      request_is_open = 0;
      if (!response_planned) plan(active_response);
      response_planned = 1;
    end
  endfunction

  protected virtual function bit may_answer_active();
    return 1;
  endfunction
endclass
