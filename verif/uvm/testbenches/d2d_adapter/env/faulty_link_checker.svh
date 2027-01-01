// Checker of the messages between both dies with a planted fault. It receives
// an {Rsp.Active} without a request, just as the link was lost. RDI is still in
// Active then, and open requests of the old link may get their answers
class faulty_link_checker extends adapter_link_checker;
  localparam int unsigned CLOCKS_MOST = 8;

  virtual rdi_if rdi_vif;

  // Number of times that the fault could be detected
  int unsigned moments;

  `uvm_component_utils(faulty_link_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      answer_nobody();
    join
  endtask

  local function bit is_lost_in_active();
    return is_active(rdi_vif.pl_state_sts) && rdi_vif.pl_inband_pres === 0;
  endfunction

  local task answer_nobody();
    bit was_present;
    forever @(posedge rdi_vif.clock) begin
      bit has_lost = was_present && is_lost_in_active();
      was_present = rdi_vif.pl_inband_pres === 1;
      if (!has_lost) continue;
      repeat ($urandom_range(CLOCKS_MOST, 1)) @(posedge rdi_vif.clock);
      if (!is_lost_in_active()) continue;
      moments++;
      write(make_answer());
    end
  endtask

  local function sideband_packet make_answer();
    sideband_packet answer = sideband_packet::type_id::create("answer");
    answer.location = SidebandLocationRdi;
    answer.direction = SidebandDirectionToRemote;
    answer.set_message(SidebandMsgLinkMgmtAdapter0RspActive, 0);
    answer.start_time = $realtime;
    return answer;
  endfunction
endclass
