// Sends words one by one and holds each until the controller takes it. The
// agent keeps the pins until a sequence releases them.
class word_driver extends uvm_driver #(word_item);
  virtual word_if word_vif;

  `uvm_component_utils(word_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    @(word_vif.tx_cb);
    forever begin
      seq_item_port.get_next_item(req);
      send(req);
      seq_item_port.item_done();
    end
  endtask

  local task send(word_item item);
    if (item.rest > 0) begin
      word_vif.tx_cb.valid <= 0;
      repeat (item.rest) @(word_vif.tx_cb);
    end
    word_vif.tx_cb.valid <= 1;
    word_vif.tx_cb.data  <= item.data;
    do @(word_vif.tx_cb); while (word_vif.tx_cb.tx_ready !== 1'b1);
    word_vif.tx_cb.valid <= 0;
  endtask
endclass
