// Software starts a training of one die, or a new one, and leaves all other
// settings unchanged
class ucie_start_seq extends ucie_sw_seq;
  localparam string LINK_CTRL = "raw_format_enable";

  // Value of the bit directly after the write. A die that is already in
  // training ignores the write.
  bit    pending;
  string field = "start_link_training";

  `uvm_object_utils(ucie_start_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t value;
    write_field(LINK_CTRL, field, 1);
    read_field(LINK_CTRL, field, value);
    pending = value;
  endtask
endclass
