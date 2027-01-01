// Sets the times the design keeps in registers. In the simulation build the
// reset values for LinkError and RESET are shorter than one sideband message. A
// die would leave LinkError before its remote has received the report, and
// would drop every message with data between its two halves.
class ucie_timing_seq extends ucie_sw_seq;
  `uvm_object_utils(ucie_timing_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  // Adapter's timeout shares the word and keeps its reset value, unless a
  // test sets another one
  task body();
    write_field("link_error_min_cycles", "link_error_min_cycles",
                cfg.link_error_cycles);
    write_field("handshake_timeout_cycles", "reset_min_cycles",
                cfg.reset_cycles_of(log.die_index));
    foreach (cfg.log[i])
      if (cfg.log[i] == log && cfg.adapter_timeout[i] >= 0)
        write_field("link_error_min_cycles", "adapter_timeout_cycles",
                    cfg.adapter_timeout[i]);
  endtask
endclass
