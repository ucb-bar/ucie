// Software reports to one die whether its power is good. Without good power the
// die has to stay in RESET.
class ucie_power_seq extends ucie_sw_seq;
  bit good;

  `uvm_object_utils(ucie_power_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    write_word("uciePwrGood", good);
  endtask
endclass
