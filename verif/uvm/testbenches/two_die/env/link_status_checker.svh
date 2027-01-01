// Checks the link status register against RDI and FDI. Software treats a
// retrain as finished once the register reports the link as up and neither
// training nor retraining. It must therefore not read this value while RDI or
// FDI is still in Retrain, not even for the one clock in which a retrain fails.
// After RDI returns to Active the Adapters still have to bring FDI to Active,
// and that can fail as well.
class link_status_checker extends uvm_component;
  virtual reg_port_if register_port_vif;
  ucie_reg_word       word;
  uvm_reg_addr_t      word_address;

  // Number of reads with the link up, of those in Retrain, and of the latter
  // with only FDI in Retrain
  local int unsigned reads_up, reads_in_retrain;
  int unsigned       reads_fdi_only;

  `uvm_component_utils(link_status_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      @(register_port_vif.was_read);
      if (register_port_vif.address == word_address) judge();
    end
  endtask

  local function void judge();
    bit link_is_up = word.extract(register_port_vif.data, "link_status");
    bit trains     = word.extract(register_port_vif.data, "link_training");
    if (!link_is_up) return;
    reads_up++;
    if (!register_port_vif.retrains) return;
    reads_in_retrain++;
    reads_fdi_only += !register_port_vif.rdi_retrains;
    if (!trains)
      `uvm_error("link_status_retrain", $sformatf(
        "expected Link Training 1 with Link Status 1 while %s, got 0 in 0x%0h",
        register_port_vif.rdi_retrains ? "RDI is in Retrain" :
                           "FDI is still in Retrain and RDI isn't", register_port_vif.data))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("link_status_read", $sformatf(
      {"%0d reads with the link up, %0d of them in Retrain, %0d of these with ",
       "only FDI in it"}, reads_up, reads_in_retrain, reads_fdi_only), UVM_LOW)
  endfunction
endclass
