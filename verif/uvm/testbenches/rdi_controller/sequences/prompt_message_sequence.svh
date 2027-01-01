// Sends one message without a delay, for a test that targets a specific clock
class prompt_message_sequence extends sideband_base_sequence;
  sideband_msg_e message;

  `uvm_object_utils(prompt_message_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    sideband_packet packet = make_message(message);
    packet.header_gap = 0;
    send_packet(packet);
  endtask
endclass
