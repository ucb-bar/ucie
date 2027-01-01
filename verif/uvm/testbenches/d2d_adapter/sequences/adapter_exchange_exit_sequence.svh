// Adapter waits for a message of the remote that never arrives, and the
// remote requests an exit just before the timeout. Once our answer is being
// sent both dies have agreed on the exit. The wait has no purpose any more, so
// no timeout may occur in the last clocks before FDI has moved
class adapter_exchange_exit_sequence extends adapter_open_request_sequence;
  typedef enum int {
    WaitForParameters,
    WaitForAnswer,
    WaitForRequest
  } wait_e;

  localparam int unsigned ROUNDS_EACH = 12;

  // Request and the answer take some clocks, and the Adapter starts its
  // count a few clocks later
  localparam int LEAD_LEAST = -15;
  localparam int LEAD_MOST = 30;
  localparam int CLOSE_CLOCKS = 6;

  // Time for which RDI stays up, in percent of the timeout
  localparam int unsigned STAY = 300;

  `uvm_object_utils(adapter_exchange_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    wait_e rows[$];
    wait_e row = row.first();
    repeat (row.num()) begin
      situation_log::expect_one({"agreed_as_time_ends_", row.name()});
      repeat (ROUNDS_EACH) rows.push_back(row);
      row = row.next();
    end
    rows.shuffle();
    foreach (rows[i]) begin
      settle();
      leave_waiting(rows[i]);
    end
    settle();
  endtask

  local task leave_waiting(wait_e row);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    sideband_msg_e way_down = pick_exit();
    realtime ends_at;
    withhold(missing(row));
    take_link_down();
    listen_anew();
    ask_above(RequestActive);
    wait_for_start(row);
    ends_at = $realtime + timeout_cycles * clock_period;
    slow_phy(share(STAY));
    wait_clocks(timeout_cycles - LEAD_LEAST -
                $urandom_range(LEAD_MOST - LEAD_LEAST));
    ask_remote(way_down, 0);
    wait (is_link_down(fdi.status) && fdi.status != StatusReset);
    hurry_phy();
    wait (is_link_down(rdi.status));
    note_answer(row, sideband_message_table::get().response_to(way_down),
                ends_at);
    p_sequencer.partner.withholds.delete();
    wait fork;
  endtask

  local function sideband_msg_e missing(wait_e row);
    case (row)
      WaitForParameters: return SidebandMsgAdvCapAdapter;
      WaitForAnswer:     return SidebandMsgLinkMgmtAdapter0RspActive;
      default:           return SidebandMsgLinkMgmtAdapter0ReqActive;
    endcase
  endfunction

  local task wait_for_start(wait_e row);
    case (row)
      WaitForParameters: wait (is_up(p_sequencer.rdi_sequencer.link.status));
      WaitForAnswer:
        wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqActive);
      default: wait_for_message(SidebandDirectionFromRemote, SidebandMsgLinkMgmtAdapter0RspActive);
    endcase
  endtask

  local function void note_answer(wait_e row, sideband_msg_e answer,
                                  realtime ends_at);
    sideband_packet packet;
    while (take_heard(packet)) begin
      realtime distance = packet.start_time - ends_at;
      if (packet.direction != SidebandDirectionToRemote || packet.message != answer) continue;
      `uvm_info("exchange_exit", $sformatf(
          "%s first bit %0.0f clocks after the end of the time, FDI in %s",
          row.name(), distance / clock_period,
          status_name(p_sequencer.fdi_sequencer.link.status)), UVM_LOW)
      if (distance > -CLOSE_CLOCKS * clock_period &&
          distance < CLOSE_CLOCKS * clock_period)
        situation_log::note({"agreed_as_time_ends_", row.name()});
    end
  endfunction
endclass
