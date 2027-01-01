// Common base of the states and the tests of the remote
virtual class remote_activity extends uvm_object;
  remote_message_port messages;
  remote_transmitter transmitter;
  remote_receiver receiver;
  remote_choices choices;
  remote_link_status status;

  function new(string name = "");
    super.new(name);
  endfunction

  function void share_with(remote_activity other);
    other.messages = messages;
    other.transmitter = transmitter;
    other.receiver = receiver;
    other.choices = choices;
    other.status = status;
  endfunction

  protected task wait_for(random_delay delay);
    #(delay.draw() * 1ns);
  endtask

  // Sends a request of the remote and returns with the response
  protected task request(sideband_msg_e message,
                         output sideband_packet response,
                         input bit [15:0] message_info = 0,
                         bit [63:0] data = 0);
    wait_for(choices.request_delay);
    messages.send(message, message_info, data);
    messages.await({sideband_message_table::get().response_to(message)},
                   response);
  endtask

  protected task request_plainly(sideband_msg_e message);
    sideband_packet response;
    request(message, response);
  endtask

  protected task answer(sideband_packet request, bit [15:0] message_info = 0,
                        bit [63:0] data = 0);
    wait_for(choices.answer_delay);
    messages.send(sideband_message_table::get().response_to(request.message),
                  message_info, data);
  endtask

  protected task await_and_answer(sideband_msg_e message);
    sideband_packet packet;
    messages.await({message}, packet);
    answer(packet);
  endtask
endclass
