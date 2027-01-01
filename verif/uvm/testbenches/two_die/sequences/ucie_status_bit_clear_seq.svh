// Clears one status bit of the link that a write of 1 clears. The other bits of
// that kind stay unchanged, and so do all settings of software.
class ucie_status_bit_clear_seq extends ucie_sw_seq;
  localparam string LINK_CTRL = "raw_format_enable";

  string field;

  `uvm_object_utils(ucie_status_bit_clear_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    write_field(LINK_CTRL, field, 1);
  endtask
endclass
