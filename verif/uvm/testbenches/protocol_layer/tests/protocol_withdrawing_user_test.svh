// User withdraws its word in Active, although FDI requires a word to stay.
// The block doesn't store the word and passes the change on, so the checks for
// a stable offer are disabled in this test only. All later words still have to
// arrive.
class protocol_withdrawing_user_test extends protocol_robustness_test;
  localparam int unsigned WITHDRAW_PERCENT_MOST = 20;

  `uvm_component_utils(protocol_withdrawing_user_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_protocol_user_agent_cfg.withdraw_percent = $urandom_range(WITHDRAW_PERCENT_MOST, 1);
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    uvm_component parts[$];
    super.end_of_elaboration_phase(phase);
    uvm_top.find_all({env.get_full_name(), ".*"}, parts);
    foreach (parts[i]) begin
      silence(parts[i], "user_word_held");
      silence(parts[i], "protocol_offer_held_until_accepted");
      silence(parts[i], "fdi_layer_flit_without_bubble");
    end
  endfunction

  local function void silence(uvm_component part, string id);
    part.set_report_severity_id_override(UVM_ERROR, id, UVM_INFO);
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_corner_sequence::type_id::create("stimulus");
  endfunction
endclass
