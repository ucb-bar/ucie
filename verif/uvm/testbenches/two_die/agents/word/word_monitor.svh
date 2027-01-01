// Reports each word that the controller takes and each one that it delivers
class word_monitor extends uvm_monitor;
  virtual word_if word_vif;

  uvm_analysis_port #(word_item) sent_ap;
  uvm_analysis_port #(word_item) arrived_ap;

  `uvm_component_utils(word_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_ap    = new("sent_ap", this);
    arrived_ap = new("arrived_ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    fork
      forever begin
        @(word_vif.tx_cb);
        if (word_vif.driving && word_vif.tx_cb.tx_valid === 1'b1 &&
            word_vif.tx_cb.tx_ready === 1'b1) publish(sent_ap, word_vif.tx_cb.tx_data);
      end
      forever begin
        @(word_vif.rx_cb);
        if (word_vif.driving && word_vif.rx_cb.rx_valid === 1'b1)
          publish(arrived_ap, word_vif.rx_cb.rx_data);
      end
    join
  endtask

  local function void publish(
    uvm_analysis_port #(word_item) ap, logic [WORD_BITS-1:0] data
  );
    word_item item = word_item::type_id::create("item");
    item.data = data;
    if ($isunknown(data))
      `uvm_error("word_has_no_unknown_bits", $sformatf("expected a known word, actual 0x%0h",
                                           data))
    ap.write(item);
  endfunction
endclass
