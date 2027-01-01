// Sends whole words of random data in both directions and checks them, as
// TileLink traffic can't set every bit of a word
class ucie_words_test extends ucie_link_test;
  `uvm_component_utils(ucie_words_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_words_vseq::get_type());
  endfunction
endclass
