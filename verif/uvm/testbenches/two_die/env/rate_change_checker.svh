// Checks that a die leaves its Lanes idle until the PHY runs at a new rate. No
// test and no completion message may be sent before the PHY has answered and
// shown a lock afterwards, since an earlier lock still belongs to the old rate.
class rate_change_checker extends uvm_subscriber #(rate_change_item);
  localparam string DONE = "MBTRAIN.SPEEDIDLE done req";

  // Die whose rate changes are received here
  int die;

  uvm_analysis_imp_packet_out #(sb_packet, rate_change_checker)
    packet_out_export;

  local rate_change_item changes [$];
  local int unsigned     dones;
  local int unsigned     tests;

  covergroup change_cg with function sample(int rate, int answer_ns,
                                            int lock_ns);
    option.per_instance = 1;
    rate_cp: coverpoint rate {bins gts [] = {[0:5]};}
    answer_cp: coverpoint answer_ns {
      bins at_once = {[0:20]};
      bins soon    = {[21:200]};
      bins later   = {[201:5000]};
      bins late    = {[5001:$]};
    }
    lock_cp: coverpoint lock_ns {
      bins with_answer = {[0:20]};
      bins soon        = {[21:5000]};
      bins late        = {[5001:$]};
    }
  endgroup

  `uvm_component_utils(rate_change_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    change_cg         = new();
  endfunction

  function void write(rate_change_item t);
    changes.push_back(t);
  endfunction

  function void write_packet_out(sb_packet packet);
    rate_change_item last = null;
    string           name;
    if (!packet.is_message()) return;
    name = packet.msg_name();
    if (name == DONE) dones++;
    else if (name inside {test_request_checker::TX_TESTS,
                          test_request_checker::RX_TESTS}) tests++;
    else return;

    // Packet has ended by now, and a new request may have been sent since
    // it began
    foreach (changes[i])
      if (changes[i].asked <= packet.start_time) last = changes[i];
    if (last != null && !last.ready_at(packet.start_time))
      `uvm_error("rate_answer_after_lock", $sformatf(
        "expected %s after an answer of the PHY and a lock, requested at %0.3f us, %s",
        name, last.asked / 1us, times_of(last)))
  endfunction

  local static function string times_of(rate_change_item change);
    if (change.answered == 0) return "not answered yet";
    if (change.locked == 0)
      return $sformatf("answered %0.3f us and no lock yet",
                       change.answered / 1us);
    return $sformatf("answered %0.3f us and locked %0.3f us",
                     change.answered / 1us, change.locked / 1us);
  endfunction

  // Each new rate needs another source or divider of the main clock
  function void check_phase(uvm_phase phase);
    int unsigned moves = 0;
    for (int i = 1; i < changes.size(); i++)
      if (changes[i].answered > 0 && changes[i].rate != changes[i-1].rate) moves++;
    if (moves > 0 && main_clock_log::changes(die) == 0)
      `uvm_error("main_clock_not_judged", $sformatf(
        "expected a checked change of the main clock for %0d new rates, actual none", moves))
  endfunction

  function void report_phase(uvm_phase phase);
    realtime slowest = 0;
    int      open    = 0;
    foreach (changes[i]) begin
      realtime elapsed = changes[i].answered - changes[i].asked;
      if (changes[i].answered == 0) begin
        open++;
        continue;
      end
      if (elapsed > slowest) slowest = elapsed;
      change_cg.sample(changes[i].rate, elapsed / 1ns,
                       changes[i].locked == 0 ? 0 :
                       (changes[i].locked - changes[i].answered) / 1ns);
    end
    `uvm_info("rate_changes", $sformatf(
      {"requested %0d rates, %0d not answered, the slowest answer took ",
       "%0.3f us, %0d done messages and %0d tests looked at"},
      changes.size(), open, slowest / 1us, dones, tests), UVM_LOW)
  endfunction
endclass
