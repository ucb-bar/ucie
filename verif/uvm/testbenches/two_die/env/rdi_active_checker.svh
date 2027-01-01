// Checks that RDI of a die enters Active only after its own answer for Active
// has been sent at the pins and the remote's answer has arrived. Until then the
// remote may not be in Active either and could miss a word. The die's own
// answer is read at its pins and not on the wires to the remote, as a test can
// hold packets back between them.
class rdi_active_checker extends uvm_subscriber #(sb_packet);
  localparam string ANSWER = "LinkMgmt.RDI.Rsp.Active";

  virtual phy_log_if phy_log_vif;
  virtual link_if    link_vif;
  int unsigned       entries;

  local bit      sent;
  local bit      active_seen;
  local realtime sent_at;
  local realtime nearest = 1s;

  `uvm_component_utils(rdi_active_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    fork
      follow_pins();
      follow_rdi();
    join
  endtask

  // New training needs new answers
  local task follow_pins();
    forever begin
      sb_packet packet = sb_packet::type_id::create("packet");
      string    name;
      @(link_vif.tx_packets);
      packet.header = link_vif.tx_header;
      if (!packet.is_message()) continue;
      name = packet.msg_name();
      if (name == ANSWER) begin
        sent    = 1;
        sent_at = $realtime;
      end else if (name.len() > 7 &&
                   name.substr(0, 6) inside {"SBINIT ", "MBTRAIN"})
        start_over();
    end
  endtask

  function void write(sb_packet t);
    if (t.is_message() && t.msg_name() == ANSWER) active_seen = 1;
  endfunction

  local function void start_over();
    sent        = 0;
    active_seen = 0;
  endfunction

  local task follow_rdi();
    bit active;

    // Registers may start with any value and hold it up to the first clock in
    // reset. From the next clock on the state of RDI is defined by the die.
    do @(posedge phy_log_vif.clock); while (phy_log_vif.reset !== 1'b1);
    forever begin
      @(posedge phy_log_vif.clock);
      if (phy_log_vif.rdi_state === FdiStateActive && !active) judge();
      if (phy_log_vif.rdi_state !== FdiStateActive && active) start_over();
      active = phy_log_vif.rdi_state === FdiStateActive;
    end
  endtask

  local function void judge();
    entries++;
    if (!sent)
      `uvm_error("rdi_active_early",
        "expected RDI in Active after the last bit of our Rsp.Active")
    if (!active_seen)
      `uvm_error("rdi_active_alone",
        "expected RDI in Active after the Rsp.Active of the remote")
    if (sent && $realtime - sent_at < nearest) nearest = $realtime - sent_at;
  endfunction

  function void report_phase(uvm_phase phase);
    if (entries > 0)
      `uvm_info("rdi_active", $sformatf(
        "RDI went to Active %0d times, %0.1f ns after our answer at least",
        entries, nearest / 1ns), UVM_LOW)
  endfunction
endclass
