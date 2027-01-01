// Sideband link checker that is switched off when the link is lost and stays
// off
class deaf_link_checker extends sideband_link_checker;
  `uvm_component_utils(deaf_link_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void set_link_down(bit is_down);
    if (is_down) super.set_link_down(1);
  endfunction
endclass
