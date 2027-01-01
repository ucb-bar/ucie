// Settings of one TileLink agent
class tl_agent_cfg extends uvm_object;
  uvm_active_passive_enum is_active = UVM_ACTIVE;
  tl_role_e               role      = TlRoleHost;

  // Number of requests that a host may have open at once
  int unsigned  max_outstanding = 1;
  virtual tl_if tl_vif;

  `uvm_object_utils(tl_agent_cfg)

  function new(string name = "");
    super.new(name);
  endfunction
endclass
