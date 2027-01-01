// Drives words and requests. A word stays until it is accepted, or until the
// user flushes it because the link is down. A request may change at any time.
class protocol_user_driver extends uvm_driver #(protocol_user_item);
  protocol_user_config cfg;
  virtual protocol_user_if protocol_user_vif;

  local protocol_user_item words[$];
  local protocol_user_item word;
  local int unsigned gap;

  // Drawn once each time the link goes down
  localparam int unsigned FLUSHES_NOW_PERCENT = 25;
  local bit was_down;
  local bit flush_is_due;

  local user_requests_t requests;
  local protocol_user_item pulses[user_request_e];

  // Remaining clocks of each pulse
  local int unsigned clocks_left[user_request_e];

  `uvm_component_utils(protocol_user_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual protocol_user_if)::get(this, "", "vif", protocol_user_vif))
      `uvm_fatal("no_interface", "no protocol_user_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    requests = 0;
    protocol_user_vif.driver_cb.requests <= requests;
    protocol_user_vif.driver_cb.enables <= '0;
    show_word();
    fork
      receive_items();
      drive_requests();
      drive_words();
    join
  endtask

  local task receive_items();
    forever begin
      seq_item_port.get_next_item(req);
      `uvm_info("item", req.convert2string(), UVM_HIGH)
      case (req.operation)
        UserOperationSendWord:   words.push_back(req);
        UserOperationSetRequest: set_request(req);
        default:                 begin
          protocol_user_vif.driver_cb.enables <= req.enables;
          req.finish();
        end
      endcase
      seq_item_port.item_done();
    end
  endtask

  // These registers keep their value in a reset of the link
  local function void set_request(protocol_user_item item);
    end_pulse(item.request);
    requests[item.request] = item.level;
    protocol_user_vif.driver_cb.requests <= requests;
    if (item.clocks == 0) item.finish();
    else begin
      pulses[item.request] = item;
      clocks_left[item.request] = item.clocks;
    end
  endfunction

  local function void end_pulse(user_request_e request);
    if (!pulses.exists(request)) return;
    pulses[request].finish();
    pulses.delete(request);
  endfunction

  local task drive_requests();
    forever begin
      user_request_e over[$];
      @(protocol_user_vif.driver_cb);
      foreach (pulses[i]) begin
        if (clocks_left[i] == 0) over.push_back(i);
        else clocks_left[i]--;
      end
      foreach (over[i]) begin
        requests[over[i]] = !pulses[over[i]].level;
        end_pulse(over[i]);
      end
      protocol_user_vif.driver_cb.requests <= requests;
    end
  endtask

  local task drive_words();
    forever begin
      @(protocol_user_vif.transmit_driver_cb);
      if (protocol_user_vif.transmit_driver_cb.reset !== 0) drop_words();
      else if (flushes_now()) flush_words();
      else step_words();
      show_word();
    end
  endtask

  local function void drop_words();
    if (word != null) word.finish(1);
    word = null;
    foreach (words[i]) words[i].finish(1);
    words.delete();
    gap = 0;
  endfunction

  local function bit flushes_now();
    bit is_down = is_link_down(protocol_user_vif.transmit_driver_cb.fdi_state);
    if (is_down && !was_down) flush_is_due = happens(cfg.flush_percent);
    was_down = is_down;
    return is_down && flush_is_due && happens(FLUSHES_NOW_PERCENT);
  endfunction

  local function void flush_words();
    // Waiting word may still be accepted in the first clock of LinkError
    end_taken_word();
    drop_words();
    flush_is_due = 0;
    gap = cfg.gap_delay.draw();
  endfunction

  local function void end_taken_word();
    if (word == null || protocol_user_vif.transmit_driver_cb.word_ready !== 1) return;
    word.finish();
    word = null;
    gap = cfg.gap_delay.draw();
  endfunction

  local function void step_words();
    end_taken_word();
    if (word != null && !was_down && happens(cfg.withdraw_percent)) begin
      word.finish(1);
      word = null;
      gap = cfg.gap_delay.draw();
      return;
    end
    if (word != null || words.size() == 0) return;
    if (gap > 0) gap--;
    else word = words.pop_front();
  endfunction

  // Without a valid word the data pins have no meaning
  local function void show_word();
    word_t noise;
    if (!std::randomize(noise)) `uvm_fatal("randomize", "noise")
    protocol_user_vif.transmit_driver_cb.word_valid <= word != null;
    protocol_user_vif.transmit_driver_cb.word <= word == null ? noise : word.word;
  endfunction
endclass
