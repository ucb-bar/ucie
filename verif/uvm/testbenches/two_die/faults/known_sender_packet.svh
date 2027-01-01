// Replaces an invalid sender of a message by the Adapter before the message is
// sent
class known_sender_packet extends sb_packet;
  localparam logic [2:0] SENDERS [] = '{3'b001, 3'b010, 3'b011};

  `uvm_object_utils(known_sender_packet)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function void fix_parity();
    if (!(header[SOURCE_BIT +: 3] inside {SENDERS}))
      header[SOURCE_BIT +: 3] = ADAPTER;
    super.fix_parity();
  endfunction
endclass
