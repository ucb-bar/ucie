// Remote grants L1 or L2 although the Adapter never requested one of them.
// The block must drop the response
class rdi_sleep_granted_test extends rdi_unasked_response_test;
  `uvm_component_utils(rdi_sleep_granted_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    answer = $urandom_range(1) ? SidebandMsgLinkMgmtRdiRspL1 : SidebandMsgLinkMgmtRdiRspL2;
  endfunction
endclass
