// Reads one field of a die, from its link control and status word by default,
// or a whole word if no field is named
class ucie_status_field_seq extends ucie_sw_seq;
  localparam string LINK_CTRL = "raw_format_enable";

  string         word = LINK_CTRL;
  string         field;
  uvm_reg_data_t value;

  `uvm_object_utils(ucie_status_field_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    if (field == "") read_word(word, value);
    else read_field(word, field, value);
  endtask
endclass
