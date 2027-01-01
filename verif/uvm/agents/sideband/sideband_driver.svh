// Sends the packets of the remote
virtual class sideband_driver extends uvm_driver #(sideband_packet);
  sideband_config cfg;

  // Only for tests of the agent itself. Scoreboards use the monitor.
  uvm_analysis_port #(sideband_packet) sent_port;

  // While the link is down packets are lost, as on the wires
  bit is_link_down;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_port = new("sent_port", this);
  endfunction

  pure virtual task send(sideband_packet packet);

  protected task send_items();
    forever begin
      seq_item_port.get_next_item(req);
      if (req.error != SidebandErrorNone && !cfg.error_injection_enabled)
        `uvm_fatal("error_injection",
                   {"disabled, but a packet requests ", req.error.name()})
      if (cfg.sends_reserved_bits) req.fill_reserved_bits();
      sent_port.write(req);
      `uvm_info("send", req.convert2string(), UVM_HIGH)
      send(req);
      seq_item_port.item_done();
    end
  endtask

  virtual task run_phase(uvm_phase phase);
    send_items();
  endtask
endclass
