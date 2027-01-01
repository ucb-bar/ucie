// Suppresses errors that follow from a neighbor that violates the stall
// handshake. Its own edges are wrong, and the Adapter's answer on RDI may still
// be in a synchronizer as the request falls. All rules apply again soon after
class broken_stall_catcher extends uvm_report_catcher;
  fdi_agent fdi;
  rdi_agent rdi;

  // More than two flops and a clock on each side
  realtime crossing_time;

  // Last edge of the PHY that violated the rules
  local realtime wrong_edge_at;

  `uvm_object_utils(broken_stall_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    if (get_severity() == UVM_ERROR && is_excused(get_id())) begin
      set_severity(UVM_INFO);
      set_message({get_id(), ": ", get_message()});
      set_id("broken_stall");
    end
    return THROW;
  endfunction

  local function bit is_excused(string id);
    case (id)
      "fdi_layer_stall_acknowledge_fall_after_request",
          "fdi_layer_stall_acknowledge_rise_after_request":
        return is_recent(fdi.driver.last_broken_stall());

      // Rules on the pins of the PHY. The PHY leaves Active only after a
      // complete handshake
      "rdi_layer_stall_request_fall_after_acknowledge",
          "rdi_layer_stall_request_rise_without_acknowledge": begin
        if (!is_recent(rdi.driver.last_upset_stall())) return 0;
        `uvm_info("upset", $sformatf("%0t after the break",
            $realtime - rdi.driver.last_broken_stall()), UVM_MEDIUM)
        wrong_edge_at = $realtime;
        return 1;
      end
      "rdi_layer_stall_acknowledge_fall_after_request",
          "rdi_layer_stall_acknowledge_rise_after_request":
        return is_recent(rdi.driver.last_broken_stall()) ||
               is_recent(wrong_edge_at);
      default: return 0;
    endcase
  endfunction

  local function bit is_recent(realtime moment);
    return moment != 0 && $realtime - moment <= crossing_time;
  endfunction
endclass
