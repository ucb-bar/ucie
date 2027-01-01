// Sends one message. For a request, the sequence waits for the response.
class sideband_message_sequence extends sideband_base_sequence;
  sideband_msg_e message;
  bit [15:0] message_info;
  bit [63:0] data;
  bit waits_for_response = 1;

  // Response, or null for a message without one and for a request that
  // ended with a LinkError or with the link
  sideband_packet response;

  `uvm_object_utils(sideband_message_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    sideband_message_table messages = sideband_message_table::get();
    int unsigned session = p_sequencer.link_session;
    if (messages.is_link_management_request(message))
      p_sequencer.reserve_link_request(message);

    // Link may go down before the message is sent. The message then
    // releases its place in the queue without being sent.
    if (p_sequencer.link_session != session) begin
      if (messages.is_link_management_request(message))
        p_sequencer.release_link_request(message);
      return;
    end
    send_message(message, message_info, data);
    if (!waits_for_response || !messages.is_request(message)) return;
    fork begin
      fork
        wait_for_response();
        wait (p_sequencer.link_session != session &&
              !p_sequencer.cfg.survives_link_loss(message));
      join_any
      disable fork;
    end join
  endtask

  local task wait_for_response();
    sideband_packet packet;
    do begin
      heard.get(packet);
      if (is_ended_by(packet)) return;
    end while (packet.direction != SidebandDirectionToRemote || packet.is_stall() ||
               !sideband_message_table::get().answers(packet.message, message));
    response = packet;
  endtask

  local function bit is_ended_by(sideband_packet packet);
    return packet.message == SidebandMsgLinkMgmtRdiReqLinkError &&
           message != SidebandMsgLinkMgmtRdiReqLinkError &&
           !p_sequencer.cfg.survives_link_loss(message) &&
           sideband_message_table::get().is_link_management_request(message);
  endfunction
endclass
