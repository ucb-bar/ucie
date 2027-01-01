// States of link training, with the names of the spec
package training_types_pkg;
  timeunit 1ns;
  timeprecision 100fs;

  import sideband_packet_pkg::*;
  import mainband_pkg::*;

  typedef enum int {
    StateReset,
    StateSbInit,
    StateMbInitParam,
    StateMbInitCal,
    StateMbInitRepairClk,
    StateMbInitRepairVal,
    StateMbInitReversalMb,
    StateMbInitRepairMb,
    StateMbTrainValVref,
    StateMbTrainDataVref,
    StateMbTrainSpeedIdle,
    StateMbTrainTxSelfCal,
    StateMbTrainRxClkCal,
    StateMbTrainValTrainCenter,
    StateMbTrainValTrainVref,
    StateMbTrainDataTrainCenter1,
    StateMbTrainDataTrainVref,
    StateMbTrainRxDeskew,
    StateMbTrainDataTrainCenter2,
    StateMbTrainLinkSpeed,
    StateMbTrainRepair,
    StateLinkInit,
    StateActive,
    StatePhyRetrain,
    StateTrainError
  } training_state_e;

  typedef enum bit [2:0] {
    RetrainEncodingTxSelfCal = 3'b001,
    RetrainEncodingSpeedIdle = 3'b010,
    RetrainEncodingRepair    = 3'b100
  } retrain_encoding_e;

  // MsgInfo of the response to a TX adjust request
  typedef enum bit [1:0] {
    TxAdjustStatusCompensated    = 2'b01,
    TxAdjustStatusNotCompensated = 2'b10,
    TxAdjustStatusStall          = 2'b11
  } tx_adjust_status_e;

  // Direction and a delay in steps of 1/64 UI
  parameter int unsigned ADJUSTMENT_BITS = 9;
  parameter int unsigned ADJUSTMENT_MOST = 2 ** ADJUSTMENT_BITS - 1;

  // Position of the single bit error in a message without data
  typedef enum int {
      HeaderFaultInfoBit, HeaderFaultControlParity, HeaderFaultDataParity, HeaderFaultRoute
  } header_fault_e;

  // Faults that can be injected into one message of the remote
  typedef enum int {
    MessageFaultNeverSent,
    MessageFaultLost,
    MessageFaultDelayed,
    MessageFaultRepeated,
    MessageFaultSentAfterState,
    MessageFaultOutOfOrder,
    MessageFaultReservedBitsSet,
    MessageFaultParityError,
    MessageFaultPacketInData,
    MessageFaultTrainingEnded,
    MessageFaultPowerLoss,
    MessageFaultUndefinedValue
  } message_fault_e;

  // Capabilities of one die, in the layout of the parameter exchange
  typedef struct packed {
    logic       has_edges;
    logic [7:0] left_edge;
    logic [7:0] right_edge;
    logic       has_swing;
    logic [4:0] swing;
  } remote_view_s;

  typedef struct packed {
    bit [47:0]  reserved;
    bit         adjusts_at_runtime;
    bit         has_sideband_extensions;
    bit         is_x8;
    bit [1:0]   module_id;
    bit         requests_quarter_rate;
    bit         requests_running_clock;
    bit [4:0]   voltage_swing;
    data_rate_e maximum_rate;
  } phy_parameters_s;

  function automatic data_rate_e lower_rate(data_rate_e first,
                                            data_rate_e second);
    return first < second ? first : second;
  endfunction

  // Width of each side after both reported the working Lanes of their own
  // Transmitters. Full is the width before the first failure
  typedef struct packed {
    lane_map_e transmit;
    lane_map_e receive;
  } link_width_s;

  // Side with a full-width Transmitter may receive the code of a narrower
  // one. Its Receiver follows. Its Transmitter follows immediately, or only
  // when the next test shows that the other die disabled those Lanes
  function automatic link_width_s settle_width(lane_map_e local_side,
                                               lane_map_e partner,
                                               lane_map_e full,
                                               bit narrows_at_once);
    link_width_s width;
    width.receive = partner != full ? partner : local_side;
    width.transmit = local_side == full && narrows_at_once ? partner : local_side;
    return width;
  endfunction

  // Speed degrade has priority over repair, and repair over a plain retrain
  function automatic retrain_encoding_e resolve_retrain(
      retrain_encoding_e first, retrain_encoding_e second);
    if (RetrainEncodingSpeedIdle inside {first, second})
      return RetrainEncodingSpeedIdle;
    if (RetrainEncodingRepair inside {first, second}) return RetrainEncodingRepair;
    return RetrainEncodingTxSelfCal;
  endfunction

  function automatic training_state_e state_after_retrain(
      retrain_encoding_e encoding);
    case (encoding)
      RetrainEncodingSpeedIdle: return StateMbTrainSpeedIdle;
      RetrainEncodingRepair:    return StateMbTrainRepair;
      default:                  return StateMbTrainTxSelfCal;
    endcase
  endfunction

  // Width at which a Transmitter can still operate, from the working Lanes.
  // All Lanes of one half of the module have to work
  function automatic lane_map_e map_of_working_lanes(lane_set_t working,
                                                     lane_map_e in_use,
                                                     bit is_x8);
    lane_set_t failing = lanes_of(in_use) & ~working;
    lane_map_e halves[2] = '{LaneMapLowerHalf, LaneMapUpperHalf};
    if (failing == 0) return in_use;
    if (is_x8) halves = '{LaneMapLowerQuarter, LaneMapSecondQuarter};
    foreach (halves[i])
      if ((lanes_of(halves[i]) & ~lanes_of(in_use)) == 0 &&
          (failing & lanes_of(halves[i])) == 0)
        return halves[i];
    return LaneMapNone;
  endfunction

  // One half of the active Lanes, or none where no further reduction is
  // possible
  function automatic lane_map_e draw_narrower_map(lane_map_e in_use,
                                                  bit is_x8);
    if (in_use == LaneMapAll && !is_x8)
      return $urandom_range(1) ? LaneMapLowerHalf : LaneMapUpperHalf;
    if (in_use == LaneMapLowerHalf && is_x8)
      return $urandom_range(1) ? LaneMapLowerQuarter : LaneMapSecondQuarter;
    return LaneMapNone;
  endfunction
endpackage
