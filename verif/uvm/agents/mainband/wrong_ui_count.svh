// Number of UI of the latest pattern that arrived with errors, per Lane and for
// all driven Lanes combined. Used only by an injected fault that counts with 16
// bits, and by the test that needs such counts
class wrong_ui_count extends uvm_object;
  localparam int unsigned COUNTER_MOST = 65535;

  // A longer pause than that between two bursts of the test
  localparam int unsigned PAUSE_UI = 100;

  // Instance that an injected fault uses, and the thresholds of the tests
  static wrong_ui_count newest;
  int unsigned threshold;

  // Patterns with more on a Lane than such a counter holds
  int unsigned overflows;

  local int unsigned on_lane[$bits(lane_set_t)];
  local int unsigned on_any;
  local bit has_overflow;
  local realtime last_ui_at;

  `uvm_object_utils(wrong_ui_count)

  function new(string name = "");
    super.new(name);
  endfunction

  function void take_ui(lane_set_t wrong, realtime at, realtime unit_interval);
    if (at - last_ui_at > PAUSE_UI * unit_interval) begin
      foreach (on_lane[lane]) on_lane[lane] = 0;
      on_any = 0;
      has_overflow = 0;
    end
    last_ui_at = at;
    if (wrong == 0) return;
    on_any++;
    foreach (on_lane[lane]) begin
      on_lane[lane] += 32'(wrong[lane]);
      if (on_lane[lane] <= COUNTER_MOST || has_overflow) continue;
      has_overflow = 1;
      overflows++;
    end
  endfunction

  // Lanes whose count would wrap to a passing value in a 16-bit counter
  function lane_set_t wrapped_lanes();
    foreach (on_lane[lane]) wrapped_lanes[lane] = is_wrapped(on_lane[lane]);
  endfunction

  function bit is_sum_wrapped();
    return is_wrapped(on_any);
  endfunction

  local function bit is_wrapped(int unsigned count);
    return count > COUNTER_MOST && count % (COUNTER_MOST + 1) <= threshold;
  endfunction
endclass
