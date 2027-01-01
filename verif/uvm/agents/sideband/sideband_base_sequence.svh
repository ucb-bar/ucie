// Common functions of all sideband sequences
virtual class sideband_base_sequence extends uvm_sequence #(sideband_packet);
  `uvm_declare_p_sequencer(sideband_sequencer)

  protected mailbox #(sideband_packet) heard;

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task pre_start();
    super.pre_start();
    heard = p_sequencer.listen();
  endtask

  virtual task post_start();
    super.post_start();
    p_sequencer.stop_listening(heard);
  endtask

  protected task send_packet(sideband_packet packet);
    start_item(packet);
    finish_item(packet);
  endtask

  protected function sideband_packet make_message(
      sideband_msg_e message, bit [15:0] message_info = 0,
      bit [63:0] data = 0);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {opcode == SidebandOpcodeMessageWithoutData;})
      `uvm_fatal("randomize", "packet")
    packet.set_message(message, message_info, data);
    return packet;
  endfunction

  protected task send_message(sideband_msg_e message,
                              bit [15:0] message_info = 0,
                              bit [63:0] data = 0);
    send_packet(make_message(message, message_info, data));
  endtask

  // Waits for this message from the design and ignores other packets
  protected task wait_for_message(sideband_msg_e message,
                                  output sideband_packet packet);
    do heard.get(packet);
    while (packet.direction != SidebandDirectionToRemote || packet.message != message);
  endtask
endclass
