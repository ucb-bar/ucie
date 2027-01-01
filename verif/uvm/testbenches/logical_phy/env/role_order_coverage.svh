// Die that sent its request first in each step with a request from both
// dies. Neither die may rely on being first
class role_order_coverage extends uvm_subscriber #(sideband_packet);
  typedef enum int {ReqOrderRemoteFirst, ReqOrderSimultaneous, ReqOrderLocalFirst} req_order_e;

  // Packets that overlapped on the wires, which operate in both directions
  // simultaneously
  localparam realtime PACKET_TIME = 80ns;

  // Time of each request that the other die hasn't matched yet
  local realtime unmatched[sideband_direction_e][sideband_msg_e][$];

  // For a test that requires the remote to be first in a certain step
  int unsigned remote_was_first[sideband_msg_e];

  `uvm_component_utils(role_order_coverage)

  covergroup orders with function sample(sideband_msg_e message,
                                         req_order_e first_requester);
    option.per_instance = 1;
    option.comment = "MBTRAIN-01, MBTRAIN-02 both roles continue independently";
    request: coverpoint message {
      bins step[] = {
        SidebandMsgSbInitDoneReq, SidebandMsgMbInitParamConfigurationReq,
        SidebandMsgMbInitCalDoneReq,
        SidebandMsgMbInitRepairClkInitReq, SidebandMsgMbInitRepairClkResultReq,
        SidebandMsgMbInitRepairClkDoneReq, SidebandMsgMbInitRepairValInitReq,
        SidebandMsgMbInitRepairValResultReq, SidebandMsgMbInitRepairValDoneReq,
        SidebandMsgMbInitReversalMbInitReq, SidebandMsgMbInitReversalMbDoneReq,
        SidebandMsgMbInitRepairMbStartReq, SidebandMsgMbInitRepairMbApplyDegradeReq,
        SidebandMsgMbInitRepairMbEndReq, SidebandMsgMbTrainValVrefStartReq,
        SidebandMsgMbTrainValVrefEndReq, SidebandMsgMbTrainDataVrefStartReq,
        SidebandMsgMbTrainDataVrefEndReq, SidebandMsgMbTrainSpeedIdleDoneReq,
        SidebandMsgMbTrainTxSelfCalDoneReq, SidebandMsgMbTrainRxClkCalStartReq,
        SidebandMsgMbTrainRxClkCalDoneReq, SidebandMsgMbTrainValTrainCenterStartReq,
        SidebandMsgMbTrainValTrainCenterDoneReq, SidebandMsgMbTrainValTrainVrefStartReq,
        SidebandMsgMbTrainValTrainVrefDoneReq, SidebandMsgMbTrainDataTrainCenter1StartReq,
        SidebandMsgMbTrainDataTrainCenter1EndReq, SidebandMsgMbTrainDataTrainVrefStartReq,
        SidebandMsgMbTrainDataTrainVrefEndReq, SidebandMsgMbTrainRxDeskewStartReq,
        SidebandMsgMbTrainRxDeskewEndReq, SidebandMsgMbTrainDataTrainCenter2StartReq,
        SidebandMsgMbTrainDataTrainCenter2EndReq, SidebandMsgMbTrainLinkSpeedStartReq,
        SidebandMsgMbTrainLinkSpeedDoneReq, SidebandMsgMbTrainRepairInitReq,
        SidebandMsgMbTrainRepairApplyDegradeReq, SidebandMsgMbTrainRepairEndReq,
        SidebandMsgPhyRetrainRetrainStartReq, SidebandMsgTrainErrorEntryReq};
    }
    order: coverpoint first_requester;
    request_and_order: cross request, order;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    orders = new();
  endfunction

  virtual function void write(sideband_packet t);
    sideband_direction_e other =
        t.direction == SidebandDirectionToRemote ? SidebandDirectionFromRemote :
            SidebandDirectionToRemote;
    realtime earlier;
    if (t.is_clock_pattern) begin
      unmatched.delete();
      return;
    end
    if (!sideband_message_table::get().is_training_request(t.message)) return;
    if (t.message inside {SidebandMsgTrainErrorEntryReq, SidebandMsgPhyRetrainRetrainStartReq,
                          SidebandMsgMbTrainLinkSpeedExitToRepairReq,
                          SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
                          SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq})
      forget_all_but(t.message);
    if (unmatched[other][t.message].size() == 0) begin
      unmatched[t.direction][t.message].push_back($realtime);
      return;
    end
    earlier = unmatched[other][t.message].pop_front();
    if (other == SidebandDirectionFromRemote && $realtime - earlier >= PACKET_TIME)
      remote_was_first[t.message]++;
    orders.sample(t.message, $realtime - earlier < PACKET_TIME ? ReqOrderSimultaneous :
                  other == SidebandDirectionToRemote ? ReqOrderLocalFirst : ReqOrderRemoteFirst);
  endfunction

  // Step has ended, so the other die won't match a pending request. The
  // request would otherwise pair with the next visit
  local function void forget_all_but(sideband_msg_e message);
    foreach (unmatched[direction])
      foreach (unmatched[direction][request])
        if (request != message) unmatched[direction][request].delete();
  endfunction
endclass
