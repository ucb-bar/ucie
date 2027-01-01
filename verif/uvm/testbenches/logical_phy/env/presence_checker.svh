// Rise of `pl_inband_pres` means that "The Die-to-Die Link has finished
// training and is ready for RDI transition to Active". With RDI in LinkReset,
// Disabled or LinkError the link is down, so no rise is allowed there
class presence_checker extends uvm_component;
  localparam realtime PIN_SETTLES = 200ps;

  int unsigned rises_judged;

  local virtual rdi_if rdi_vif;

  `uvm_component_utils(presence_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(posedge rdi_vif.pl_inband_pres);
      #(PIN_SETTLES);
      if (rdi_vif.reset !== 0) continue;
      judging_log::note(get_name());
      rises_judged++;
      if (rdi_vif.pl_state_sts inside {StatusLinkReset, StatusDisabled,
                                   StatusLinkError})
        `uvm_error("no_presence_while_down", $sformatf(
            "expected pl_inband_pres to stay low, actual a rise in %s",
            state_status_e'(rdi_vif.pl_state_sts)))
    end
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("presence_summary", $sformatf("%0d rises checked", rises_judged), UVM_LOW)
  endfunction
endclass
