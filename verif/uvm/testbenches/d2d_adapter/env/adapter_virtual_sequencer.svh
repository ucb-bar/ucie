// Gives a test access to all agents around the Adapter
class adapter_virtual_sequencer extends uvm_sequencer;
  layer_sequencer fdi_sequencer;
  layer_sequencer rdi_sequencer;
  sideband_sequencer remote_sequencer;

  // Software above the Protocol Layer
  sideband_sequencer software_sequencer;
  uvm_sequencer #(adapter_register_item) register_sequencer;
  uvm_sequencer #(mailbox_access) mailbox_sequencer;
  sideband_adapter_partner partner;

  `uvm_component_utils(adapter_virtual_sequencer)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
