// Interface of every checker and coverage collector of the Adapter. The link
// state already has its new value when a change is reported
interface class adapter_watcher;
  pure virtual function void restart();
  pure virtual function void note_rdi_change(logic [3:0] from,
                                             layer_event item);
  pure virtual function void note_fdi_change(logic [3:0] from,
                                             layer_event item);
  pure virtual function void note_rdi_event(layer_event item);
  pure virtual function void note_fdi_event(layer_event item);

  // SidebandDirectionToRemote are the messages of the Adapter
  pure virtual function void note_message(sideband_packet packet);
  pure virtual function void note_register_event(adapter_register_event item);
  pure virtual function void note_rdi_word(layer_flit word);
  pure virtual function void note_fdi_word(layer_flit word);
endclass
