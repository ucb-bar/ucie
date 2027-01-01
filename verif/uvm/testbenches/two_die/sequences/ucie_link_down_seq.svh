// Checks that one die's registers show a link that is down, or a training that
// has ended
class ucie_link_down_seq extends ucie_sw_seq;
  localparam string LINK_CTRL = "raw_format_enable";

  string   field = "link_status";

  // Register shows the state slightly after the last message
  realtime limit = 1us;

  `uvm_object_utils(ucie_link_down_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t value = 1;
    realtime       start = $realtime;
    while (value != 0 && $realtime - start < limit)
      read_field(LINK_CTRL, field, value);
    if (value != 0)
      `uvm_error("down_status", $sformatf(
        "expected %s to read 0 on %s within %0.0f us, it reads 1", field,
        log.get_name(), limit / 1us))
  endtask
endclass
