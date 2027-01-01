// Data of {AdvCap.Adapter}, highest bit first
typedef struct packed {
  bit [31:0] reserved;
  bit        management_transport;
  bit        stack_1_bandwidth_limit;
  bit        stack_0_bandwidth_limit;
  bit        enhanced_multi_protocol;
  bit        latency_optimized_with_optional_bytes;
  bit        latency_optimized_without_optional_bytes;
  bit        standard_256b_start_header;
  bit        standard_256b_end_header;
  bit        flit_format_68b;
  bit        upstream_port;
  bit        downstream_port;
  bit [8:0]  retimer_credits;
  bit        retimer;
  bit        cxl_latency_optimized_format_6;
  bit        cxl_latency_optimized_format_5;
  bit        stack_1;
  bit        stack_0;
  bit        multi_protocol;
  bit        retry;
  bit        streaming;
  bit        pcie_flit_mode;
  bit        cxl_256b_flit_mode;
  bit        flit_mode_68b;
  bit        raw_format;
} adapter_capabilities_s;

// The only supported mode, Streaming protocol in Raw Format on one stack
function automatic adapter_capabilities_s raw_streaming_capabilities();
  adapter_capabilities_s capabilities = '0;
  capabilities.streaming = 1;
  capabilities.raw_format = 1;
  capabilities.stack_0 = 1;
  return capabilities;
endfunction

// Sets capabilities that a die of another vendor may add without a change of
// the result. Raw Format has priority over all other formats, and the other
// capabilities need support from both dies.
function automatic adapter_capabilities_s add_unused_capabilities(
    adapter_capabilities_s capabilities);
  capabilities.reserved = $urandom();
  capabilities.retry = $urandom();
  capabilities.flit_format_68b = $urandom();
  capabilities.standard_256b_end_header = $urandom();
  capabilities.standard_256b_start_header = $urandom();
  capabilities.latency_optimized_without_optional_bytes = $urandom();
  capabilities.latency_optimized_with_optional_bytes = $urandom();
  capabilities.management_transport = $urandom();

  // Credit count has no meaning, as this remote is no Retimer
  capabilities.retimer_credits = $urandom();
  randcase
    2: ;
    1: capabilities.downstream_port = 1;
    1: capabilities.upstream_port = 1;
  endcase

  // If both dies support both stacks, stack 0 is selected
  randcase
    3: ;
    1: capabilities.stack_1 = 1;
    1: {capabilities.multi_protocol, capabilities.stack_1} = '1;
    1: begin
      {capabilities.enhanced_multi_protocol, capabilities.stack_1} = '1;
      capabilities.multi_protocol = $urandom();
      capabilities.stack_0_bandwidth_limit = $urandom();
      capabilities.stack_1_bandwidth_limit = $urandom();
    end
  endcase
  return capabilities;
endfunction

// Whether two dies agree on Streaming in Raw Format. This design refuses a
// Retimer, although the spec permits one.
function automatic bit agree_on_raw_streaming(adapter_capabilities_s one,
                                              adapter_capabilities_s other);
  return one.streaming && other.streaming &&
         one.raw_format && other.raw_format &&
         one.stack_0 && other.stack_0 && !one.retimer && !other.retimer;
endfunction
