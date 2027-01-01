// Request of the Protocol Layer of one die. The controller holds the
// request until software withdraws it.
class ucie_protocol_seq extends ucie_sw_seq;
  localparam string REQUEST = "proto_link_reset";

  link_down_e wanted = LinkDownStays;

  // Requests LinkError in place of the selected state
  bit         error;

  `uvm_object_utils(ucie_protocol_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    if (error) pulse_field(REQUEST, "proto_link_error");
    else case (wanted)
      LinkDownReset:    pulse_field(REQUEST, "proto_link_reset");
      LinkDownDisabled: pulse_field(REQUEST, "proto_disable");
      default:       write_word(REQUEST, 0);
    endcase
  endtask
endclass
