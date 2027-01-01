// Sends some complete packets, followed by a header without its data
class sideband_lone_header_sequence extends sideband_base_sequence;
  localparam int unsigned PACKETS_MOST = 4;

  `uvm_object_utils(sideband_lone_header_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat ($urandom_range(PACKETS_MOST)) begin
      if ($urandom_range(1)) send_message(SidebandMsgErrMsgFatal);
      else send_offer(SidebandErrorNone);
    end
    send_offer(SidebandErrorMissingData);
  endtask

  local task send_offer(sideband_error_e fault);
    sideband_packet offer = sideband_packet::type_id::create("offer");
    if (!offer.randomize() with {opcode == SidebandOpcodeMessageWithData;
                                 message == SidebandMsgAdvCapAdapter;})
      `uvm_fatal("randomize", "offer")
    offer.error = fault;
    send_packet(offer);
  endtask
endclass
