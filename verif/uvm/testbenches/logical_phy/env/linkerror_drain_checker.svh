// In LinkError with a stall pending the Adapter may still offer words until it
// acknowledges. "If the lower layer decides to perform a
// pl_stallreq/lp_stallack handshake, it must provide pl_trdy to the upper layer
// to drain the packets"
class linkerror_drain_checker extends uvm_component;
  // Spec has no time for that. As in Active, this is a limit of the
  // testbench, and the report contains the longest wait
  localparam int unsigned ACCEPT_CLOCKS = 500;

  int unsigned drains_checked;
  int unsigned words_taken;
  local int unsigned longest_wait;

  local virtual rdi_if rdi_vif;

  `uvm_component_utils(linkerror_drain_checker)

  covergroup drains with function sample(bit was_offered, int unsigned words);
    option.per_instance = 1;
    option.comment = "LinkError with pl_stallreq up and no lp_stallack yet";
    offered: coverpoint was_offered;
    taken: coverpoint words {
      bins none = {0};
      bins one = {1};
      bins some = {[2:4]};
      bins many = {[5:$]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    drains = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    int unsigned clocks;
    int unsigned words;
    bit was_offered;
    bit was_open;
    forever begin
      layer_pins_s pins;
      bit is_open;
      @(rdi_vif.monitor_transmit_cb);
      pins = rdi_vif.monitor_transmit_cb.pins;
      is_open = rdi_vif.monitor_transmit_cb.reset === 0 &&
                pins.pl_state_sts === StatusLinkError &&
                pins.pl_stallreq === 1 && pins.lp_stallack !== 1;
      if (is_open && !was_open) begin
        clocks = 0;
        words = 0;
        was_offered = 0;
      end
      if (!is_open && was_open) begin
        drains.sample(was_offered, words);
        drains_checked += was_offered;
        words_taken += words;
      end
      was_open = is_open;
      if (!is_open || pins.lp_valid !== 1 || pins.lp_irdy !== 1) continue;
      was_offered = 1;
      if (pins.pl_trdy === 1) begin
        judging_log::note(get_name());
        words++;
        clocks = 0;
      end else begin
        clocks++;
        if (clocks > longest_wait) longest_wait = clocks;
        if (clocks == ACCEPT_CLOCKS) `uvm_error("link_error_drains", $sformatf(
            "expected pl_trdy within %0d clocks of a word in LinkError",
            ACCEPT_CLOCKS))
      end
    end
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("sideband_drains", $sformatf(
        "%0d checked, %0d words taken, the longest wait %0d clocks",
        drains_checked, words_taken, longest_wait), UVM_LOW)
  endfunction
endclass
