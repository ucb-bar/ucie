// Remote sends a response and directly behind it a request that was ready
// in the same clock. The request arrives before or after the response has
// changed the RDI state
class answer_and_ask_sequence extends sideband_base_sequence;
  sideband_msg_e answer;
  sideband_msg_e request;

  // Current RDI state
  layer_link_status link;

  localparam int unsigned GAP_MOST = 20;

  `uvm_object_utils(answer_and_ask_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // Request is reserved before the response is sent, as the response ends
  // the link
  virtual task body();
    p_sequencer.reserve_link_request(request);
    send_message(answer);
    if ($urandom_range(3) != 0) wait (is_link_down(link.status));
    #($urandom_range(GAP_MOST) * 1ns);
    send_message(request);
  endtask
endclass
