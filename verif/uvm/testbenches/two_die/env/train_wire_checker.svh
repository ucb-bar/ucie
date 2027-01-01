// Checks the wires that one die drives while the link trains. The forwarded
// clock is off until the mainband is first used, Track is low outside its own
// calibration, and the data Lanes stay low while only Valid is trained.
class train_wire_checker extends uvm_subscriber #(link_window);
  localparam string CLOCK_OFF_STEPS [] = '{
    "RESET", "SBINIT", "MBINIT.PARAM"};
  localparam string DATA_LOW_STEPS [] = '{
    "MBTRAIN.VALVREF", "MBTRAIN.VALTRAINCENTER", "MBTRAIN.VALTRAINVREF"};
  localparam string TRACK_LOW_STEPS [] = '{
    "MBTRAIN.VALVREF", "MBTRAIN.DATAVREF", "MBTRAIN.VALTRAINCENTER",
    "MBTRAIN.VALTRAINVREF", "MBTRAIN.DATATRAINCENTER1",
    "MBTRAIN.DATATRAINVREF", "MBTRAIN.RXDESKEW", "MBTRAIN.DATATRAINCENTER2",
    "MBTRAIN.LINKSPEED"};

  local int unsigned checked [string];

  `uvm_component_utils(train_wire_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Only periods with the clock running are reported, so each one is a test
  function void write(link_window t);
    if (t.step inside {CLOCK_OFF_STEPS})
      `uvm_error("clock_early", $sformatf(
        "expected the clock transmitters off in %s, actual %0d edges", t.step,
        t.stats.clk_edges))
    if (t.step inside {DATA_LOW_STEPS})
      for (int lane = 0; lane < UCIE_LANES; lane++)
        check_low(t, lane, $sformatf("data Lane %0d", lane));
    if (t.step inside {TRACK_LOW_STEPS}) begin
      check_low(t, LINK_TRACK, "Track");
      if (!checked.exists(t.step)) checked[t.step] = 0;
      checked[t.step]++;
    end
  endfunction

  local function void check_low(link_window t, int lane, string wire_name);
    if (t.stats.toggles[lane] == 0 && t.levels[lane] !== 1'b1) return;
    `uvm_error("train_wire", $sformatf(
      "expected %s low in %s, actual %0d edges and level %b", wire_name, t.step,
      t.stats.toggles[lane], t.levels[lane]))
  endfunction

  function void report_phase(uvm_phase phase);
    string text = "";
    foreach (checked[step]) text = {text, $sformatf(" %s %0d", step, checked[step])};
    `uvm_info("train_wire", {"tests watched per step,", text}, UVM_LOW)
  endfunction
endclass
