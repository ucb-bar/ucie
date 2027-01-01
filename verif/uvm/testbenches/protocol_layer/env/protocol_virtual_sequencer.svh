// Gives tests access to both sides of the Protocol Layer
class protocol_virtual_sequencer extends uvm_sequencer;
  protocol_env_config cfg;
  layer_sequencer fdi_sequencer;
  uvm_sequencer #(protocol_user_item) protocol_user_sequencer;

  // Transitions that the Adapter may make, for a test that restricts them
  layer_permission permission;

  // Both report from the pins whether an intended situation has occurred
  protocol_scene_watcher scenes;
  protocol_error_checker error_checker;

  `uvm_component_utils(protocol_virtual_sequencer)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
