// Settings of all layer agents, with the defaults for RDI
class rdi_config extends layer_config;
  // When a link goes down, the PHY passes through TRAINERROR, which needs a
  // request and a response over the sideband. At least one whole message has to
  // cross after RDI has left Active. The shortest message has no data.
  localparam realtime MESSAGE_TIME = HEADER_BITS * SIDEBAND_BIT_TIME;

  `uvm_object_utils(rdi_config)

  function new(string name = "");
    super.new(name);
    config_location = SidebandLocationRdi;
    link_down_time = MESSAGE_TIME;
  endfunction
endclass
