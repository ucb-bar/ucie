// Data Lane may toggle while no data is sent, but not more often than
// scrambled data does. Only a long idle time shows this, because scrambled data
// is balanced only over many UI.
//
// With a terminated remote a Lane may also be released once it held its last
// bit through the postamble. The Lane has to be driven again before the next
// data
class idle_data_checker extends uvm_subscriber #(mainband_slice);
  localparam logic [3:0] ACTIVE_CODE = 5;

  // Low half of a Valid frame still has data
  localparam int unsigned DATA_BEHIND_VALID = 4;

  // Scrambled data changes in every other UI, with a deviation of 8 in 256. A
  // deviation of six times that value never occurs
  localparam int unsigned WINDOW_UI = 256;
  localparam int unsigned CHANGES_MOST = WINDOW_UI / 2 + 48;

  remote_link_status status;

  int unsigned windows_judged;
  int unsigned lanes_released;
  int unsigned lanes_held;
  int unsigned lanes_toggled;

  local virtual control_if control_vif;
  local int unsigned low_ui;
  local int unsigned window_ui;
  local int unsigned changes[DATA_LANES];
  local lane_set_t last_data;
  local int unsigned held_ui[DATA_LANES];
  local lane_set_t last_driven;

  `uvm_component_utils(idle_data_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual function void write(mainband_slice t);
    if (control_vif.link_state !== ACTIVE_CODE) begin
      low_ui = 0;
      start_window();
      last_driven = t.drives.data;
      return;
    end
    judge_drives(t);
    foreach (t.levels[ui]) begin
      if (t.levels[ui].valid === 0) low_ui++;
      else begin
        low_ui = 0;
        start_window();
      end
      if (low_ui > DATA_BEHIND_VALID) note_idle(t.levels[ui].data);
      foreach (held_ui[lane])
        held_ui[lane] = low_ui <= DATA_BEHIND_VALID ||
                        t.levels[ui].data[lane] !== last_data[lane] ?
                        0 : held_ui[lane] + 1;
      last_data = t.levels[ui].data;
    end
  endfunction

  local function void judge_drives(mainband_slice t);
    int unsigned postamble = status.receives_quarter_rate() ?
                             QUARTER_RATE_POSTAMBLE : HALF_RATE_POSTAMBLE;
    lane_set_t release_drivers = last_driven & ~t.drives.data;
    lane_set_t needed = lanes_of(status.remote_transmit_map) &
                        lanes_of(status.receive_map);
    bit has_data = 0;
    foreach (t.levels[ui]) if (t.levels[ui].valid !== 0) has_data = 1;
    foreach (release_drivers[lane]) if (release_drivers[lane]) begin
      lanes_released++;
      if (held_ui[lane] < postamble)
        `uvm_error("data_held_before_off", $sformatf(
            "expected Lane %0d held for %0d UI first, actual %0d", lane,
            postamble, held_ui[lane]))
    end
    if (has_data && (needed & ~(last_driven & t.drives.data)) != 0)
      `uvm_error("data_on_before_start", $sformatf(
          "expected Lanes %04h driven before the data, actual %04h", needed,
          last_driven & t.drives.data))
    last_driven = t.drives.data;
  endfunction

  local function void start_window();
    window_ui = 0;
    foreach (changes[lane]) changes[lane] = 0;
  endfunction

  local function void note_idle(lane_set_t data);
    foreach (changes[lane])
      if (data[lane] !== last_data[lane]) changes[lane]++;
    window_ui++;
    if (window_ui == WINDOW_UI) judge();
  endfunction

  local function void judge();
    judging_log::note(get_name());
    windows_judged++;
    foreach (changes[lane]) begin
      if (changes[lane] == 0) lanes_held++;
      else lanes_toggled++;
      if (changes[lane] > CHANGES_MOST)
        `uvm_error("idle_data_toggle_rate", $sformatf(
            "expected at most %0d changes of Lane %0d in %0d UI, actual %0d",
            CHANGES_MOST, lane, WINDOW_UI, changes[lane]))
    end
    start_window();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("idle_data_summary", $sformatf(
        {"%0d windows checked, Lanes held in %0d and toggled in %0d, ",
         "released %0d times"}, windows_judged, lanes_held, lanes_toggled,
        lanes_released), UVM_LOW)
  endfunction
endclass
