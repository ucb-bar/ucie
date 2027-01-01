// Adds the checker for the PHY's receive data to the shared monitor
class rdi_monitor extends layer_monitor #(virtual rdi_if);
  rdi_receive_checker receive_checker;

  `uvm_component_utils(rdi_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void build_checkers();
    super.build_checkers();
    receive_checker =
        rdi_receive_checker::type_id::create("receive_checker", this);
    receive_checker.cfg = cfg;
    watchers.push_back(receive_checker);
  endfunction
endclass
