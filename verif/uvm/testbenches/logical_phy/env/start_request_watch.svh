// The start requests of the D2C tests of both sides, for tests that check
// whether their settings took effect
class start_request_watch extends uvm_subscriber #(sideband_packet);
  typedef struct {
    bit is_ours;
    bit trains_valid;
    bit [15:0] burst_ui;
  } start_s;

  remote_link_status status;
  start_s starts[$];

  `uvm_component_utils(start_request_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    start_s start;
    if (t.is_clock_pattern ||
        !(t.message inside {SidebandMsgStartTxInitDToCPointTestReq,
                            SidebandMsgStartTxInitDToCEyeSweepReq,
                            SidebandMsgStartRxInitDToCPointTestReq,
                            SidebandMsgStartRxInitDToCEyeSweepReq})) return;
    start.is_ours = t.direction == SidebandDirectionToRemote;
    start.trains_valid = status.state inside {
        StateMbTrainValVref, StateMbTrainValTrainCenter, StateMbTrainValTrainVref};
    start.burst_ui = pattern_settings::from_message(
        t.message_info, t.data, start.trains_valid).burst_ui;
    starts.push_back(start);
    `uvm_info("test_started", $sformatf("%s test of %s with %0d UI",
        start.is_ours ? "our" : "the remote's",
        start.trains_valid ? "Valid" : "data", start.burst_ui), UVM_LOW)
  endfunction
endclass
