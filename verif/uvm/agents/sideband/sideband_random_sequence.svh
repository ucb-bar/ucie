// Sends random legal packets without a response, then random requests. Runs
// next to the remote sequence, which responds to the other side.
class sideband_random_sequence extends sideband_base_sequence;
  localparam int unsigned ACCESSES_MOST = 5;

  rand int unsigned length;
  constraint moderate_length_c { length inside {[10:40]}; }

  `uvm_object_utils(sideband_random_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (length)
      randcase
        3: start_exchange();
        2: send_unanswered();
        1: send_registers();
      endcase
  endtask

  // Link initialization has its own sequence. An RDI request needs a remote
  // that follows its state.
  local task start_exchange();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    sideband_message_table messages = sideband_message_table::get();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    do
      if (!packet.randomize() with {
            opcode inside {SidebandOpcodeMessageWithoutData, SidebandOpcodeMessageWithData};})
        `uvm_fatal("randomize", "request")
    while (!messages.is_request(packet.message) || packet.is_stall() ||
           packet.message == SidebandMsgSbInitDoneReq ||
           packet.message_code == 8'h01);
    request.message = packet.message;
    request.message_info = packet.message_info;
    request.data = packet.data;
    request.start(p_sequencer, this);
  endtask

  local task send_unanswered();
    sideband_message_table messages = sideband_message_table::get();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    do
      if (!packet.randomize() with {
            opcode inside {SidebandOpcodeMessageWithoutData, SidebandOpcodeMessageWithData};})
        `uvm_fatal("randomize", "message")
    while (messages.is_request(packet.message) ||
           messages.is_response(packet.message) ||
           packet.message inside {SidebandMsgSbInitOutOfReset, SidebandMsgNopCrd});
    send_packet(packet);
  endtask

  local task send_registers();
    sideband_register_sequence registers =
        sideband_register_sequence::type_id::create("registers");
    if (!registers.randomize() with {accesses <= ACCESSES_MOST;})
      `uvm_fatal("randomize", "registers")
    registers.start(p_sequencer, this);
  endtask
endclass
