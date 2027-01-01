// Requests one fault, which the driver injects at the first opportunity. Needs
// cfg.error_injection_enabled.
class layer_error_sequence extends layer_base_sequence;
  layer_error_e error;

  `uvm_object_utils(layer_error_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // Some faults have to be visible at the end of reset, so the driver has to
  // receive them before that
  virtual task pre_start();
  endtask

  virtual task body();
    layer_seq_item item = make_item(LayerOperationInjectError);
    item.error = error;
    if (error == LayerErrorConfigWithoutCredit) send_requests(2 * CONFIG_CREDITS_MAX);

    // Packet itself is legal, but not from this sender
    else if (error == LayerErrorRequestFromAdapter) send_requests(1);
    else begin
      give(item);
      item.wait_finished();
    end
  endtask

  // More requests than credits, sent faster than credits return
  local task send_requests(int unsigned count);
    repeat (count) begin
      layer_seq_item item = make_item(LayerOperationSendConfig);
      sideband_location_e bus = p_sequencer.cfg.config_location;
      item.packet = sideband_packet::type_id::create("packet");
      if (!item.packet.randomize() with {location == bus;
                                         opcode == SidebandOpcodeMemoryRead32;})
        `uvm_fatal("randomize", "packet")
      item.error = error;
      give(item);
      item.wait_finished();
    end
  endtask
endclass
