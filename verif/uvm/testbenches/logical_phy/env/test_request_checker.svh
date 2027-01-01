// Checks each test that the design starts. Each step defines the side of the
// wires that starts its tests. The settings are those of the state unless
// software replaced them with the Training Setup registers
class test_request_checker extends uvm_subscriber #(sideband_packet);
  logical_phy_config cfg;

  local virtual control_if control_vif;

  int unsigned requests_checked;

  // Pattern of the state that the design requested last
  local pattern_kind_e kind = PatternKindLfsr;

  // Tests of a reference voltage or of the deskew are for the local Receiver,
  // and those that center the clock or determine the good Lanes are for the
  // local Transmitter
  typedef enum int {TestedSideNone, TestedSideLocalReceiver, TestedSideLocalTransmitter,
      TestedSideTransmitterPointTest} tested_side_e;
  local tested_side_e side;

  // Job of software selects the clock phase that the remote has to send with
  software_tuner software;
  tuner_driver tuner;

  `uvm_component_utils(test_request_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    if (t.direction != SidebandDirectionToRemote) return;
    if (!t.is_clock_pattern) note_side(t.message);
    case (t.message)
      SidebandMsgMbTrainValVrefStartReq, SidebandMsgMbTrainValTrainCenterStartReq,
      SidebandMsgMbTrainValTrainVrefStartReq:
        kind = PatternKindValid;
      SidebandMsgMbInitRepairMbStartReq:
        kind = PatternKindLaneId;
      SidebandMsgMbTrainDataVrefStartReq, SidebandMsgMbTrainDataTrainCenter1StartReq,
      SidebandMsgMbTrainDataTrainVrefStartReq, SidebandMsgMbTrainRxDeskewStartReq,
      SidebandMsgMbTrainDataTrainCenter2StartReq, SidebandMsgMbTrainLinkSpeedStartReq:
        kind = PatternKindLfsr;
      SidebandMsgStartTxInitDToCPointTestReq, SidebandMsgStartTxInitDToCEyeSweepReq,
      SidebandMsgStartRxInitDToCPointTestReq, SidebandMsgStartRxInitDToCEyeSweepReq:
        judge(t);
      SidebandMsgMbTrainLinkSpeedDoneReq: judge_change();
      default: ;
    endcase
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  // Software changed a setting during a Retrain, so the design has to return to
  // PHYRETRAIN, regardless of the remote
  local function void judge_change();
    if (control_vif.has_runtime_change === 1)
      `uvm_error("change_has_request", {
          "expected {MBTRAIN.LINKSPEED exit to phy retrain req} after a new ",
          "setting, actual {MBTRAIN.LINKSPEED done req}"})
  endfunction

  local function void note_side(sideband_msg_e message);
    case (message)
      SidebandMsgMbTrainValVrefStartReq, SidebandMsgMbTrainDataVrefStartReq,
      SidebandMsgMbTrainValTrainVrefStartReq, SidebandMsgMbTrainDataTrainVrefStartReq,
      SidebandMsgMbTrainRxDeskewStartReq:
        side = TestedSideLocalReceiver;
      SidebandMsgMbTrainValTrainCenterStartReq, SidebandMsgMbTrainDataTrainCenter1StartReq,
      SidebandMsgMbTrainDataTrainCenter2StartReq:
        side = TestedSideLocalTransmitter;
      SidebandMsgMbInitRepairMbStartReq, SidebandMsgMbTrainLinkSpeedStartReq:
        side = TestedSideTransmitterPointTest;
      default: ;
    endcase
  endfunction

  local function void judge_side(sideband_packet t);
    bit is_right;
    case (side)
      TestedSideLocalReceiver: is_right = t.message inside {
          SidebandMsgStartRxInitDToCPointTestReq,
          SidebandMsgStartRxInitDToCEyeSweepReq};
      TestedSideLocalTransmitter: is_right = t.message inside {
          SidebandMsgStartTxInitDToCPointTestReq,
          SidebandMsgStartTxInitDToCEyeSweepReq};
      TestedSideTransmitterPointTest: is_right =
          t.message == SidebandMsgStartTxInitDToCPointTestReq;
      default: is_right = 0;
    endcase
    if (!is_right)
      `uvm_error("test_by_expected_side", $sformatf(
          "expected a test %s, actual %s", side.name(), t.convert2string()))
  endfunction

  // Active tuner selects a sweep or a point test
  local function void judge_kind(sideband_packet t);
    bit is_sweep = t.message inside {SidebandMsgStartTxInitDToCEyeSweepReq,
                                     SidebandMsgStartRxInitDToCEyeSweepReq};
    bit wanted = software.is_running ? software.job_is_sweep : tuner.sweeps;
    if (!(side inside {TestedSideLocalReceiver, TestedSideLocalTransmitter})) return;
    if (is_sweep != wanted)
      `uvm_error("test_matches_job", $sformatf("expected a %s, actual %s",
                                              wanted ? "sweep" : "point test",
                                              t.convert2string()))
  endfunction

  local function void judge(sideband_packet t);
    pattern_settings wanted = pattern_settings::continuous(kind);
    pattern_settings seen = pattern_settings::from_message(
        t.message_info, t.data, kind == PatternKindValid);

    // Lane numbers are detected by consecutive correct ones, so no error is
    // allowed
    if (kind != PatternKindLaneId)
      wanted.error_threshold = cfg.lane_error_threshold;
    if (cfg.overrides_tests) begin
      wanted.copy(cfg.test_setup);
      if (kind == PatternKindValid) wanted.kind = PatternKindValid;
    end
    if (software.is_running &&
        t.message == SidebandMsgStartRxInitDToCPointTestReq)
      wanted.clock_phase = software.job_phase;
    judging_log::note(get_name());
    requests_checked++;
    judge_side(t);
    judge_kind(t);
    if (!seen.compare(wanted))
      `uvm_error("test_as_configured", $sformatf("expected %s, actual %s",
                                             wanted.convert2string(),
                                             seen.convert2string()))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("test_reqs", $sformatf("%0d requests checked",
                                         requests_checked), UVM_LOW)
  endfunction
endclass
