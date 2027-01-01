// Delays each word by the latency of the PHY, and then drives it to the bumps
// on the Lanes that are enabled at that time
class phy_transmitter extends uvm_subscriber #(mainband_slice);
  phy_model_config cfg;

  uvm_analysis_port #(mainband_slice) bump_port;

  local mainband_slice pending[$];

  // Until this time the wire carries the last frame of Valid with its
  // postamble, for the injected faults
  static realtime valid_leaves_until;

  `uvm_component_utils(phy_transmitter)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bump_port = new("bump_port", this);
  endfunction

  // Word leaves on the edge that ends its last UI
  virtual function void write(mainband_slice t);
    mainband_slice word;
    pending.push_back(t);
    note_valid(t);
    if (pending.size() < cfg.transmit_delay_words + 2) return;
    word = pending.pop_front();
    word = word.copy_shape();
    word.drives = t.drives;
    word.start = $realtime - word.levels.size() * word.unit_interval();
    bump_port.write(word);
  endfunction

  // Frame ends half a group after its last high UI
  local function void note_valid(mainband_slice t);
    realtime leaves_at = $realtime +
        cfg.transmit_delay_words * t.levels.size() * t.unit_interval();
    foreach (t.levels[ui])
      if (t.levels[ui].valid === 1)
        valid_leaves_until = leaves_at + t.unit_interval() *
            (ui + 1 + GROUP_UI / 2 + postamble_groups(0) * GROUP_UI);
  endfunction
endclass
