// Both dies report their capabilities and select the common settings
class remote_param_state extends remote_exchange_state;
  `uvm_object_utils(remote_param_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(0, 0, 0, 0);
    status.local_parameters = choices.parameters();
  endfunction

  protected virtual task run_requester();
    sideband_packet response;
    request(SidebandMsgMbInitParamConfigurationReq, response, 0,
            status.local_parameters);
  endtask

  protected virtual task run_responder();
    sideband_packet packet;
    messages.await({SidebandMsgMbInitParamConfigurationReq}, packet);
    status.remote_parameters = packet.data;
    status.negotiated_rate =
        lower_rate(status.local_parameters.maximum_rate,
                   status.remote_parameters.maximum_rate);
    if (choices.answers_parameter_mismatch) begin
      status.has_parameter_mismatch = 1;
      answer(packet, 0, parameter_mismatch());
    end else answer(packet, 0, resolved_parameters());
  endtask

  // Rate other than the highest common one, or a clock mode that the design
  // didn't request
  local function phy_parameters_s parameter_mismatch();
    phy_parameters_s answer = resolved_parameters();
    data_rate_e rate = answer.maximum_rate;
    if ($urandom_range(1)) begin
      answer.requests_running_clock ^= 1;
      return answer;
    end
    if (!std::randomize(rate) with {
      rate inside {[DataRate4Gt:DataRate32Gt]};
      rate != answer.maximum_rate;
    })
      `uvm_fatal("randomize_failed", "no legal value of rate")
    answer.maximum_rate = rate;
    return answer;
  endfunction

  local function phy_parameters_s resolved_parameters();
    phy_parameters_s local_side = status.local_parameters;
    phy_parameters_s partner = status.remote_parameters;
    phy_parameters_s resolved = '0;
    resolved.maximum_rate = status.negotiated_rate;
    resolved.requests_running_clock = partner.requests_running_clock;
    resolved.requests_quarter_rate = partner.requests_quarter_rate &&
                                  may_run_quarter_rate(status.negotiated_rate);
    resolved.has_sideband_extensions = local_side.has_sideband_extensions &&
                                       partner.has_sideband_extensions;
    resolved.adjusts_at_runtime = local_side.adjusts_at_runtime &&
                                  partner.adjusts_at_runtime;
    return resolved;
  endfunction

  protected virtual function training_state_e next_state();
    status.transmit_map = status.full_width();
    status.receive_map = status.full_width();
    status.remote_receive_map = status.full_width();
    status.remote_transmit_map = status.full_width();
    return StateMbInitCal;
  endfunction
endclass
