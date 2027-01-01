// Common part of both layer models. In each clock the driver samples the
// pins of the other side, updates its state machines and drives its own pins.
virtual class layer_driver #(type vif_t = int) extends
    uvm_driver #(layer_seq_item);
  layer_config cfg;
  vif_t layer_vif;
  layer_permission permission;

  // Only for tests of the agent itself. Scoreboards use the monitor.
  uvm_analysis_port #(layer_seq_item) sent_port;

  layer_link_status link_status;

  // Sampled pins of both sides, and the values that this side drives next
  protected layer_pins_s now;
  protected layer_pins_s next;
  protected bit [DATA_BITS_MAX-1:0] next_data;

  // Reset that started and ended between two clock edges
  local realtime reset_rise_time;
  local bit reset_pending;

  // For one clock, inverts bits of the data pins or makes one of them unknown
  protected logic [DATA_BITS_MAX-1:0] data_fault;

  protected layer_clock_request own_clock;
  protected layer_acknowledger clock_answer;

  protected layer_broken_level stall_level;
  protected layer_config_channel config_channel;

  protected layer_seq_item state_items[$];
  protected layer_seq_item data_items[$];
  protected layer_seq_item clock_items[$];
  protected layer_seq_item error_items[$];

  protected layer_seq_item flit;
  protected int unsigned beat;
  protected int unsigned flit_gap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_port = new("sent_port", this);
    permission = layer_permission::type_id::create("permission");
  endfunction

  pure virtual protected task wait_clock();
  pure virtual protected function bit in_reset();
  pure virtual protected function void sample_pins();
  pure virtual protected function void step_engines();

  pure virtual protected function void drive_control_pins(layer_pins_s pins);
  pure virtual protected function void drive_data_pins(layer_pins_s pins);

  pure virtual protected task drive_data_clocks();
  pure virtual protected function void accept_state_item(layer_seq_item item);

  // Changes the pins for one clock. Returns 0 while the fault can't occur.
  pure virtual protected function bit apply_fault(
      layer_error_e error, ref layer_pins_s pins);

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(vif_t)::get(this, "", "vif", layer_vif))
      `uvm_fatal("no_interface", "no interface named vif")
    own_clock = layer_clock_request::type_id::create("own_clock");
    own_clock.is_tied_high = cfg.holds_clock_request;
    own_clock.release_delay = cfg.acknowledge_delay;
    clock_answer = layer_acknowledger::type_id::create("clock_answer");
    clock_answer.answer_delay = cfg.acknowledge_delay;
    stall_level = layer_broken_level::type_id::create("stall_level");
    config_channel = layer_config_channel::type_id::create("config_channel");
    config_channel.width = cfg.config_width;
    config_channel.gap_delay = cfg.gap_delay;
    config_channel.link = link_status;
    config_channel.partner_credits =
        cfg.role == LayerRoleUpper ? cfg.lower_config_credits
                                : cfg.upper_config_credits;
  endfunction

  virtual task run_phase(uvm_phase phase);
    restart();
    drive_control_pins(next);
    drive_data_pins(next);
    fork
      receive_items();
      drive_clocks();
      watch_reset();
      if (cfg.has_separate_clocks) drive_data_clocks();
    join
  endtask

  function realtime last_broken_stall();
    return stall_level.last_break;
  endfunction

  function realtime last_upset_stall();
    return stall_level.last_upset;
  endfunction

  // For a link that went down with data still waiting to be sent
  function void flush_data();
    abandon_items(data_items);
  endfunction

  local task receive_items();
    forever begin
      seq_item_port.get_next_item(req);
      dispatch(req);
      seq_item_port.item_done();
    end
  endtask

  local function void dispatch(layer_seq_item item);
    `uvm_info("item", item.convert2string(), UVM_HIGH)
    if (item.error != LayerErrorNone && !cfg.error_injection_enabled)
      `uvm_fatal("error_injection", {"disabled, but an item requests ",
                                     item.error.name()})
    if (cfg.has_separate_clocks && !is_on_config_bus(item.error))
      `uvm_fatal("error_injection", {"aimed at a single clock, ",
                                     item.error.name()})
    case (item.operation)
      LayerOperationSendData:
        if (item.data.size() == cfg.flit_bytes() || item.is_error_alone)
          data_items.push_back(item);
        else `uvm_fatal("item", $sformatf("expected %0d bytes, actual %s",
                                          cfg.flit_bytes(),
                                          item.convert2string()))
      LayerOperationSendConfig: begin
        if (cfg.sends_reserved_bits) item.packet.fill_reserved_bits();
        config_channel.add(item);
        sent_port.write(item);
      end
      LayerOperationHoldClock:   clock_items.push_back(item);
      LayerOperationInjectError: error_items.push_back(item);
      default:                   accept_state_item(item);
    endcase
  endfunction

  // Configuration bus uses the control clock, regardless of the clock of
  // the data
  local function bit is_on_config_bus(layer_error_e error);
    return error inside {LayerErrorNone, LayerErrorConfigWithoutClock,
                         LayerErrorConfigPhaseMissing, LayerErrorConfigCreditSurplus,
                         LayerErrorConfigCreditNotReturned, LayerErrorConfigWithoutCredit};
  endfunction

  local task drive_clocks();
    forever begin
      wait_clock();
      sample_pins();
      if (had_reset()) restart();
      else step_engines();
      show_pins();
    end
  endtask

  // Both sides share the reset, so a reset between two clocks also ends the
  // pending work
  local task watch_reset();
    forever begin
      @(posedge layer_vif.reset);
      reset_rise_time = $realtime;
      reset_pending = 1;
    end
  endtask

  // Reset that rises with this clock belongs to the next one
  local function bit had_reset();
    if (!in_reset() && (!reset_pending || reset_rise_time == $realtime)) return 0;
    reset_pending = 0;
    return 1;
  endfunction

  local function void show_pins();
    layer_pins_s pins = next;
    data_fault = 0;
    if (may_fault() && apply_fault(error_items[0].error, pins)) begin
      `uvm_info("fault", error_items[0].error.name(), UVM_LOW)
      error_items[0].finish(now.pl_state_sts);
      void'(error_items.pop_front());
    end
    drive_control_pins(pins);
    if (!cfg.has_separate_clocks) drive_data_pins(pins);
  endfunction

  protected function void hide_data_bit();
    data_fault[$urandom_range(cfg.data_bytes * BITS_PER_BYTE - 1)] = 1'bx;
  endfunction

  // During reset the values of the pins have no meaning, except at its end
  local function bit may_fault();
    return error_items.size() != 0 &&
           (!in_reset() || error_items[0].error == LayerErrorPinHighOutOfReset);
  endfunction

  protected virtual function void restart();
    next = '0;
    next_data = 0;
    data_fault = 0;
    own_clock.restart();
    clock_answer.restart();
    config_channel.restart();
    abandon_items(state_items);
    abandon_items(data_items);
    abandon_items(clock_items);
    abandon_flit();
  endfunction

  protected function void abandon_items(ref layer_seq_item items[$]);
    foreach (items[i]) items[i].finish(StatusReset, 1);
    items.delete();
  endfunction

  protected function void abandon_flit();
    if (flit != null) flit.finish(now.pl_state_sts, 1);
    flit = null;
  endfunction

  protected function void step_clock_items();
    if (clock_items.size() == 0) return;
    own_clock.need();
    if (!own_clock.is_granted()) return;
    if (clock_items[0].clocks > 0) clock_items[0].clocks--;
    else begin
      clock_items[0].finish(now.pl_state_sts);
      void'(clock_items.pop_front());
    end
  endfunction

  // Number of words that were passed to the driver and are not on the pins
  // yet
  function int unsigned count_waiting_words();
    return data_items.size();
  endfunction

  protected function bit take_flit();
    if (data_items.size() == 0) return 0;
    if (flit_gap > 0) begin
      flit_gap--;
      return 0;
    end
    flit = data_items.pop_front();
    beat = 0;
    show_beat();
    return 1;
  endfunction

  protected function void show_beat();
    if (flit.is_error_alone) return;
    for (int unsigned i = 0; i < cfg.data_bytes; i++)
      next_data[BITS_PER_BYTE*i+:BITS_PER_BYTE] =
          flit.data[beat*cfg.data_bytes+i];
  endfunction

  protected function bit finish_beat();
    beat++;
    if (beat < cfg.flit_beats) begin
      show_beat();
      return 0;
    end
    flit.finish(now.pl_state_sts);
    sent_port.write(flit);
    flit = null;
    flit_gap = cfg.gap_delay.draw();
    return 1;
  endfunction
endclass
