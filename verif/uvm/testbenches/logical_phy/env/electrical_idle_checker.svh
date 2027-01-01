// "If errors are encountered, the UCIe Module sets its Transmitters to an
// electrical idle state and sends {MBTRAIN.LINKSPEED error req}", and the other
// die "enters electrical idle on its Receiver and sends the {MBTRAIN.LINKSPEED
// error resp}". So each pin has to be high from the first bit of the message
// until the design leaves LINKSPEED or a die requests a Retrain instead. Both
// are low in LINKINIT and Active
class electrical_idle_checker extends uvm_subscriber #(sideband_packet);
  localparam logic [3:0] MBTRAIN_CODE = 3;
  localparam logic [3:0] LINKINIT_CODE = 4;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [4:0] LINKSPEED_STEP = 5'h13;

  // The monitor reports the message for a Retrain after its last bit, and other
  // packets may be sent before it. The spec gives no time
  localparam realtime TIME_TO_LEAVE = 1us;

  typedef enum int {ElectricalIdleTransmitters, ElectricalIdleReceivers} end_e;

  int unsigned times_idle[end_e];
  int unsigned clocks_in_link;

  local virtual control_if control_vif;
  local realtime rose_at[end_e];
  local bit is_wanted[end_e];
  local int unsigned visit;
  local bit goes_to_retrain;
  local bit has_complained;

  `uvm_component_utils(electrical_idle_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(posedge control_vif.transmitters_idle);
        rose_at[ElectricalIdleTransmitters] = $realtime;
      end
      forever begin
        @(posedge control_vif.receivers_idle);
        rose_at[ElectricalIdleReceivers] = $realtime;
      end
      forever begin
        @(negedge control_vif.transmitters_idle);
        judge_fall(ElectricalIdleTransmitters);
      end
      forever begin
        @(negedge control_vif.receivers_idle);
        judge_fall(ElectricalIdleReceivers);
      end
      forever begin
        @(control_vif.link_state or control_vif.training_step or control_vif.reset);
        visit++;
        is_wanted.delete();
        goes_to_retrain = 0;
      end
      forever begin
        @(control_vif.cb);
        judge_link();
      end
    join
  endtask

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern || !is_in_linkspeed()) return;
    if (t.message inside {SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq,
                          SidebandMsgMbTrainLinkSpeedExitToPhyRetrainResp}) begin
      goes_to_retrain = 1;
      is_wanted.delete();
    end
    if (t.direction != SidebandDirectionToRemote || goes_to_retrain) return;
    if (t.message == SidebandMsgMbTrainLinkSpeedErrorReq)
      judge_start(ElectricalIdleTransmitters, t);
    if (t.message == SidebandMsgMbTrainLinkSpeedErrorResp) judge_start(ElectricalIdleReceivers, t);
  endfunction

  local function bit is_in_linkspeed();
    return control_vif.reset === 0 && control_vif.link_state === MBTRAIN_CODE &&
           control_vif.training_step === LINKSPEED_STEP;
  endfunction

  local function logic pin(end_e place);
    return place == ElectricalIdleTransmitters ? control_vif.transmitters_idle :
                                   control_vif.receivers_idle;
  endfunction

  local function void judge_start(end_e place, sideband_packet t);
    judging_log::note(get_name());
    times_idle[place]++;
    is_wanted[place] = 1;
    if (pin(place) !== 1 || rose_at[place] > t.start_time)
      `uvm_error("electrical_idle_with_error", $sformatf(
          "expected the design's %s idle at %0t as %s starts, actual 0b%b since %0t",
          place.name(), t.start_time, t.message.name(), pin(place),
          rose_at[place]))
  endfunction

  // State may change in the same time step as the pin
  local function void judge_fall(end_e place);
    int unsigned fell_in = visit;
    realtime fell_at = $realtime;
    if (!is_wanted.exists(place)) return;
    fork
      begin
        #(TIME_TO_LEAVE);
        report_fall(place, fell_in, fell_at);
      end
    join_none
  endfunction

  local function void report_fall(end_e place, int unsigned fell_in,
                                  realtime fell_at);
    if (visit != fell_in || goes_to_retrain) return;
    `uvm_error("electrical_idle_with_error", $sformatf(
        "expected the design's %s idle to the end of LINKSPEED, actual a fall at %0t",
        place.name(), fell_at))
  endfunction

  local function void judge_link();
    if (control_vif.cb.reset !== 0 ||
        !(control_vif.cb.link_state inside {LINKINIT_CODE, ACTIVE_CODE})) begin
      has_complained = 0;
      return;
    end
    clocks_in_link++;
    if (control_vif.cb.transmitters_idle === 0 && control_vif.cb.receivers_idle === 0 ||
        has_complained) return;
    has_complained = 1;
    `uvm_error("no_electrical_idle_in_link", $sformatf(
        "in state %0d expected no idle, actual Transmitters 0b%b, Receivers 0b%b",
        control_vif.cb.link_state, control_vif.cb.transmitters_idle,
        control_vif.cb.receivers_idle))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("electrical_idle_summary", $sformatf(
        "Transmitters %0d times, Receivers %0d times, none in %0d clocks",
        times_idle[ElectricalIdleTransmitters], times_idle[ElectricalIdleReceivers],
            clocks_in_link),
        UVM_LOW)
  endfunction
endclass
