// At the end of LINKSPEED one die has sent its done request while the other one
// has found errors. "Any outstanding {MBTRAIN.LINKSPEED done req} must be
// abandoned", so a done request may be sent before the last bit of the error
// request arrives. Both dies then have to continue as the errors require, which
// training_end_checker checks
class linkspeed_crossing_coverage extends uvm_subscriber #(sideband_packet);
  typedef enum int {ExchangeOverlapping, ExchangeCompletedEarlier} exchange_overlap_e;

  // Indexed by the die that sent the request, 0 for none in this visit
  local realtime done_began[sideband_direction_e];
  local realtime done_ended[sideband_direction_e];
  local realtime error_began[sideband_direction_e];
  local realtime error_ended[sideband_direction_e];

  // Set for a crossed exchange until the resulting exit
  local bit is_crossed;
  local sideband_direction_e crossed_from;
  local exchange_overlap_e crossed_at;
  int unsigned to_repair[sideband_direction_e][exchange_overlap_e];
  int unsigned to_lower_rate[sideband_direction_e][exchange_overlap_e];

  `uvm_component_utils(linkspeed_crossing_coverage)

  covergroup crossed with function sample(sideband_direction_e done_from,
                                          exchange_overlap_e distance,
                                          bit is_repair);
    option.per_instance = 1;
    option.comment = "MBTRAIN-22, a done request that has to be abandoned";
    who_was_done: coverpoint done_from;
    how_close: coverpoint distance;
    goes_to_repair: coverpoint is_repair;
    all: cross who_was_done, how_close;
    ways_on: cross who_was_done, goes_to_repair;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    crossed = new();
  endfunction

  local function void start_over();
    done_began.delete();
    done_ended.delete();
    error_began.delete();
    error_ended.delete();
    is_crossed = 0;
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) begin
      start_over();
      return;
    end
    case (t.message)
      SidebandMsgMbTrainDataTrainCenter2EndReq, SidebandMsgTrainErrorEntryReq: start_over();
      SidebandMsgMbTrainLinkSpeedDoneReq: begin
        done_began[t.direction] = t.start_time;
        done_ended[t.direction] = $realtime;
        look_for_crossing(t.direction);
      end

      // Done request with a response is no longer outstanding
      SidebandMsgMbTrainLinkSpeedDoneResp:
        done_began.delete(t.direction == SidebandDirectionToRemote ? SidebandDirectionFromRemote :
                          SidebandDirectionToRemote);
      SidebandMsgMbTrainLinkSpeedErrorReq: begin
        error_began[t.direction] = t.start_time;
        error_ended[t.direction] = $realtime;
        look_for_crossing(t.direction == SidebandDirectionToRemote ? SidebandDirectionFromRemote :
                          SidebandDirectionToRemote);
      end
      SidebandMsgMbTrainRepairInitReq, SidebandMsgMbTrainSpeedIdleDoneReq:
        if (is_crossed) begin
          crossed.sample(crossed_from, crossed_at,
                         t.message == SidebandMsgMbTrainRepairInitReq);
          if (t.message == SidebandMsgMbTrainRepairInitReq)
            to_repair[crossed_from][crossed_at]++;
          else to_lower_rate[crossed_from][crossed_at]++;
          is_crossed = 0;
        end
      default: ;
    endcase
  endfunction

  // Order in which the two requests complete doesn't matter
  local function void look_for_crossing(sideband_direction_e done_from);
    sideband_direction_e error_from =
        done_from == SidebandDirectionToRemote ? SidebandDirectionFromRemote :
            SidebandDirectionToRemote;
    if (!done_began.exists(done_from) || !error_began.exists(error_from) ||
        done_began[done_from] >= error_ended[error_from]) return;
    is_crossed = 1;
    crossed_from = done_from;
    crossed_at = done_ended[done_from] > error_began[error_from] ?
                 ExchangeOverlapping : ExchangeCompletedEarlier;
  endfunction

  local function void tell(int unsigned times, sideband_direction_e done_from,
                           exchange_overlap_e distance, string next);
    `uvm_info("done_req_withdrawn", $sformatf(
        "%0d %s, %s, then %s", times, done_from.name(), distance.name(), next),
              UVM_LOW)
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    foreach (to_repair[done_from, distance])
      tell(to_repair[done_from][distance], done_from, distance, "REPAIR");
    foreach (to_lower_rate[done_from, distance])
      tell(to_lower_rate[done_from][distance], done_from, distance,
           "SPEEDIDLE");
  endfunction
endclass
