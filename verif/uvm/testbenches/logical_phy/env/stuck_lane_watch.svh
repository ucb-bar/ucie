// Design's data Lanes that toggled in the data patterns, as received by the
// remote
class stuck_lane_watch extends uvm_subscriber #(mainband_slice);
  remote_link_status status;

  int unsigned bursts;

  local lane_set_t seen_high;
  local lane_set_t seen_low;
  local bit was_valid;

  `uvm_component_utils(stuck_lane_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void start_over();
    bursts = 0;
    seen_high = '0;
    seen_low = '0;
  endfunction

  function lane_set_t still_among(lane_set_t lanes);
    return lanes & ~(seen_high & seen_low);
  endfunction

  virtual function void write(mainband_slice t);
    if (!(status.state inside {StateMbTrainDataVref, StateMbTrainDataTrainCenter1,
                               StateMbTrainDataTrainVref, StateMbTrainRxDeskew,
                               StateMbTrainDataTrainCenter2, StateMbTrainLinkSpeed}))
      return;
    foreach (t.levels[ui]) begin
      bit has_valid = t.levels[ui].valid && t.drives.valid;
      if (has_valid) begin
        if (!was_valid) bursts++;
        seen_high |= t.levels[ui].data;
        seen_low |= ~t.levels[ui].data;
      end
      was_valid = has_valid;
    end
  endfunction
endclass
