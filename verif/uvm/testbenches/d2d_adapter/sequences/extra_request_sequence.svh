// Remote reads registers without a credit for the last of its requests. The
// bus still has room for all of them
class extra_request_sequence extends layer_base_sequence;
  // More than the four that the remote may have open
  localparam int unsigned REQUESTS_LEAST = 5;
  localparam int unsigned REQUESTS_MOST = 10;

  `uvm_object_utils(extra_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_seq_item items[$];
    int unsigned requests = $urandom_range(REQUESTS_MOST, REQUESTS_LEAST);
    for (int unsigned i = 0; i < requests; i++) begin
      layer_seq_item item = make_item(LayerOperationSendConfig);
      item.packet = make_read(i);
      items.push_back(item);
      give(item);
    end
    foreach (items[i]) items[i].wait_finished();
  endtask

  // Different tag for each, so that every answer finds its request
  local function sideband_packet make_read(bit [4:0] own_tag);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {
          location == SidebandLocationRdi;
          opcode == SidebandOpcodeMemoryRead32;
          address == {own_tag, 2'b00};
          byte_enable == 8'h0F;
          poison == 0;
          credit_return == 0;
          tag == own_tag;
        }) `uvm_fatal("randomize", "read")
    packet.destination = REMOTE_DESTINATION;
    packet.set_route();
    return packet;
  endfunction
endclass
