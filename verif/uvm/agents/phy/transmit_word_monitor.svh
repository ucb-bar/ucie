// Publishes each word that the controller sends to the PHY, with the enabled
// Lanes
class transmit_word_monitor extends uvm_monitor;
  virtual word_port_if word_port_vif;

  uvm_analysis_port #(mainband_slice) word_port;

  `uvm_component_utils(transmit_word_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    word_port = new("word_port", this);
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(word_port_vif.transmit_cb);
      word_port.write(collect_word());
    end
  endtask

  local function mainband_slice collect_word();
    mainband_slice word = mainband_slice::type_id::create("word");
    word.start = $realtime;
    word.rate = data_rate_e'(word_port_vif.rate);
    word.levels = new[WORD_UI];
    foreach (word.levels[ui]) begin
      foreach (word.levels[ui].data[lane])
        word.levels[ui].data[lane] = word_port_vif.transmit_cb.transmit_data[lane][ui];
      word.levels[ui].valid = word_port_vif.transmit_cb.transmit_valid[ui];
      word.levels[ui].track = word_port_vif.transmit_cb.transmit_track[ui];
      word.levels[ui].clock_p = word_port_vif.transmit_cb.transmit_clock_p[ui];
      word.levels[ui].clock_n = word_port_vif.transmit_cb.transmit_clock_n[ui];
    end
    word.drives.data = word_port_vif.transmit_cb.transmit_data_enable;
    word.drives.valid = word_port_vif.transmit_cb.transmit_valid_enable;
    word.drives.track = word_port_vif.transmit_cb.transmit_track_enable;
    word.drives.clock = word_port_vif.transmit_cb.transmit_clock_enable;
    return word;
  endfunction
endclass
