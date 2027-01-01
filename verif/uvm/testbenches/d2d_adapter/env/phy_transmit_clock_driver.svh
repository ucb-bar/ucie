// Transmit clock of a PHY that pauses it as for a new rate or phase. Every
// pause ends without a request, and the first one may last until the training
class phy_transmit_clock_driver extends transmit_clock_driver;
  local virtual rdi_if rdi_vif;

  `uvm_component_utils(phy_transmit_clock_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    runs_for_words_only = 0;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no rdi_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    if ($urandom_range(1)) begin
      let_run(0);
      wait (rdi_vif.pl_phyinrecenter === 1);
    end
    super.run_phase(phase);
  endtask
endclass
