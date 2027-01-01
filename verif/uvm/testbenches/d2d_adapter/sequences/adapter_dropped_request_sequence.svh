// Adapter's request for Active waits behind a completion as the link fails
// or retrains. The request is obsolete then and has to be dropped, as the
// Adapter sends a new one on the next link
class adapter_dropped_request_sequence extends adapter_waiting_answer_sequence;
  // Clocks from the end of the exchange. The registers answer at about the time
  // at which the request is due, and the link ends while the completion is on
  // the bus
  localparam int unsigned ANSWER_DELAY_MOST = 5;
  localparam int unsigned END_DELAY_LEAST = 2;

  // Remote delays its capabilities, so that a read reaches the registers
  // before the exchange ends
  localparam int unsigned EXCHANGE_DELAY_LEAST = 40;
  localparam int unsigned EXCHANGE_DELAY_MOST = 60;

  // Limit for the exchange, which may never end
  localparam int unsigned EXCHANGE_MOST = 4000;

  // Set by the test. The packets are taken at the pins, as the remote doesn't
  // receive a packet that is on the bus while the link ends
  realtime clock_period;
  uvm_tlm_analysis_fifo #(sideband_packet) seen_packets;

  // Longest time that the request took to leave with an empty bus, indexed by
  // whether FDI requested Active before the exchange ended
  local realtime longest_wait[bit];

  `uvm_object_utils(adapter_dropped_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    registers.delay.set_range(0, 0);
    p_sequencer.rdi_sequencer.cfg.gap_delay.set_range(0, 0);
    p_sequencer.rdi_sequencer.cfg.transition_delay.set_range(0, 0);
    p_sequencer.remote_sequencer.cfg.response_delay.set_range(EXCHANGE_DELAY_LEAST,
                                                    EXCHANGE_DELAY_MOST);
    p_sequencer.fdi_sequencer.cfg.raises_error_at_once = 1;
    p_sequencer.fdi_sequencer.cfg.request_delay.set_range(0, 0);
    settle();
    repeat (ROUNDS) play_round("");
    finish_scene("request_behind_completion_as_link_ends");
    settle();
  endtask

  protected virtual task play_round(string scene);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    take_link_down();
    fork
      bring_up();
      begin
        rdi.wait_for_status(StatusActive);

        // Not earlier, as an access from the training still needs its answer
        registers.holds_answers = 1;
        fork
          read_register();
        join_none
        wait_for_exchange();
        end_behind_request();
      end
    join
    wait fork;
  endtask

  local task end_behind_request();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    realtime ready_at = $realtime;
    realtime ended_at;
    bit had_asked = p_sequencer.fdi_sequencer.link.request == RequestActive;
    bit is_asking;
    fork
      begin
        wait_clocks($urandom_range(ANSWER_DELAY_MOST));
        registers.holds_answers = 0;
      end
      begin
        wait_clocks($urandom_range(END_DELAY_LEAST + completion_clocks() + 1,
                                   END_DELAY_LEAST));
        end_link();
      end
    join
    wait (rdi.status != StatusActive);
    ended_at = $realtime;
    is_asking = p_sequencer.fdi_sequencer.link.request == RequestActive;
    wait_clocks(completion_clocks() + 1);
    if (is_asking) note_request(had_asked, ready_at, ended_at);
  endtask

  // Only the PHY can end the link within the next clocks
  local task end_link();
    if (!layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status)) return;
    randcase
      4: command_phy(StatusLinkError);
      1: command_phy(StatusRetrain);
      1: raise_link_error();
    endcase
  endtask

  // Request was due before the link ended, and it never left, as a
  // completion was on the bus
  local function void note_request(bit had_asked, realtime ready_at,
                                   realtime ended_at);
    realtime last_completion = 0;
    realtime left_at = 0;
    sideband_packet packet;
    while (seen_packets.try_get(packet)) begin
      if (packet.direction != SidebandDirectionToRemote ||
          packet.start_time < ready_at) continue;
      if (is_completion(packet.opcode)) last_completion = packet.start_time;
      if (packet.message == SidebandMsgLinkMgmtAdapter0ReqActive)
        left_at = packet.start_time;
    end
    if (left_at != 0) begin
      if (last_completion == 0 &&
          (!longest_wait.exists(had_asked) ||
           left_at - ready_at > longest_wait[had_asked]))
        longest_wait[had_asked] = left_at - ready_at;
      return;
    end
    if (longest_wait.exists(had_asked) && last_completion != 0 &&
        ended_at >= ready_at + longest_wait[had_asked] - clock_period &&
        ended_at < last_completion + completion_clocks() * clock_period)
      situation_log::note("request_behind_completion_as_link_ends");
  endfunction

  local task wait_for_exchange();
    repeat (EXCHANGE_MOST) begin
      if (p_sequencer.partner.is_agreed()) return;
      wait_clocks(1);
    end
  endtask
endclass
