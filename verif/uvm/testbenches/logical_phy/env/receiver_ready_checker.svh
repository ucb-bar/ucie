// Controller has to enable a Receiver early enough before the remote may
// send on that Lane, so that each PHY within the interface requirements is
// ready for the first UI. This applies to the clock as well. In REPAIRCLK the
// design itself reports when it is ready, and the remote's pattern on both
// clock Lanes and Track may follow immediately
class receiver_ready_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_packet #(sideband_packet, receiver_ready_checker) packet_imp;
  virtual word_port_if word_port_vif;
  local virtual control_if control_vif;
  remote_link_status status;

  // PHY may take as long as one sideband message
  localparam realtime SETTLING_TIME = 80ns;

  int unsigned bursts_checked;
  int unsigned answers_checked;

  local receiver_enables enables;

  // One side has ended the training. A response may still be in the queue at
  // that time, but no pattern follows
  local bit is_training_abandoned;
  local bit was_valid;

  `uvm_component_utils(receiver_ready_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    enables = receiver_enables::type_id::create("enables");
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual word_port_if)::get(this, "", "vif", word_port_vif))
      `uvm_fatal("missing_interface", "no word_port_if named vif")
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
    enables.word_port_vif = word_port_vif;
  endfunction

  virtual task run_phase(uvm_phase phase);
    enables.follow();
  endtask

  // Called when the last bit of the design's response has been sent
  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern) is_training_abandoned = 0;
    else if (t.message == SidebandMsgTrainErrorEntryReq) is_training_abandoned = 1;
    if (is_training_abandoned || t.direction != SidebandDirectionToRemote || t.is_clock_pattern ||
        t.message != SidebandMsgMbInitRepairClkInitResp ||
        control_vif.reset !== 0) return;
    judging_log::note(get_name());
    answers_checked++;
    if (!enables.clock_ready(SETTLING_TIME) ||
        !enables.track_ready(SETTLING_TIME))
      `uvm_error("clock_receivers_ready", $sformatf(
          {"expected the clock Lanes and Track on for %0t before the design's response, ",
           "actual 0b%0b and 0b%0b"}, SETTLING_TIME,
          enables.clock_ready(SETTLING_TIME),
          enables.track_ready(SETTLING_TIME)))
  endfunction

  // Only the start of a burst counts, because a Receiver may be disabled after
  // a test. The remote may start one before it detects a Domain Reset of the
  // design
  virtual function void write(mainband_slice t);
    lane_set_t used = '0;
    bit has_valid;
    foreach (t.levels[ui]) begin
      used |= t.levels[ui].data & t.drives.data;
      has_valid |= t.levels[ui].valid & t.drives.valid;
    end
    if (has_valid && !was_valid && control_vif.reset === 0) check_start(used);
    was_valid = has_valid;
  endfunction

  local function void check_start(lane_set_t used);
    lane_set_t late = used & lanes_of(status.remote_receive_map) &
                      ~enables.data_ready(SETTLING_TIME);
    judging_log::note(get_name());
    bursts_checked++;
    if (!is_training_abandoned && !enables.clock_ready(SETTLING_TIME))
      `uvm_error("clock_receivers_ready", $sformatf(
          "in %s expected the clock Lanes on for %0t before a burst, actual %s",
          status.state.name(), SETTLING_TIME, "later or off"))
    if (!enables.valid_ready(SETTLING_TIME) || late != 0)
      `uvm_error("receiver_on_in_time", $sformatf(
          "in %s expected Valid and Lanes %04h on for %0t, actual %s %04h",
          status.state.name(), used, SETTLING_TIME,
          enables.valid_ready(SETTLING_TIME) ? "late Lanes" :
                                               "late Valid and Lanes",
          late))
    if (status.state == StateActive) check_unused();
  endfunction

  local function void check_unused();
    lane_set_t unused = word_port_vif.receive_data_enable &
                        ~lanes_of(status.remote_receive_map);
    if (unused != 0)
      `uvm_error("unused_receivers_off", $sformatf(
          "expected Lanes outside the width off, actual %04h on", unused))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("receiver_ready",
              $sformatf("%0d bursts and %0d responses checked", bursts_checked,
                        answers_checked), UVM_LOW)
  endfunction
endclass
