// Accepts every request at once and sends the answers of its sequence in the
// order in which they arrive.
class tl_device_driver extends uvm_driver #(tl_seq_item);
  tl_agent_cfg cfg;

  `uvm_component_utils(tl_device_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    tl_seq_item item;
    cfg.tl_vif.device_cb.a_ready   <= 1'b1;
    cfg.tl_vif.device_cb.d_valid   <= 1'b0;
    cfg.tl_vif.device_cb.d_opcode  <= '0;
    cfg.tl_vif.device_cb.d_size    <= '0;
    cfg.tl_vif.device_cb.d_source  <= '0;
    cfg.tl_vif.device_cb.d_data    <= '0;
    cfg.tl_vif.device_cb.d_denied  <= 1'b0;
    cfg.tl_vif.device_cb.d_corrupt <= 1'b0;
    forever begin
      seq_item_port.get_next_item(item);
      cfg.tl_vif.device_cb.d_valid  <= 1'b1;
      cfg.tl_vif.device_cb.d_opcode <= item.is_write() ? TlDOpcodeAck : TlDOpcodeAckData;
      cfg.tl_vif.device_cb.d_size   <= item.size;
      cfg.tl_vif.device_cb.d_source <= item.source;
      cfg.tl_vif.device_cb.d_data   <= item.rsp_data;
      do @(cfg.tl_vif.device_cb); while (cfg.tl_vif.device_cb.d_ready !== 1'b1);
      cfg.tl_vif.device_cb.d_valid <= 1'b0;
      seq_item_port.item_done();
    end
  endtask
endclass
