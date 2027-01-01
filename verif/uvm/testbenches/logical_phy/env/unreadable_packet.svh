// Neither die supports management packets or priority packets, so a header with
// one of their opcodes is undefined here, like a header with a reserved opcode.
// An undefined value in a defined field is an error, and no other field of such
// a header is reliable. The pattern of SBINIT isn't a packet.
//
// Request for the registers of a management fabric is defined and has a known
// length. No compliant remote sends one, but its end can be determined
function automatic bit is_unreadable(sideband_packet t);
  return !t.is_clock_pattern &&
         (t.has_bad_parity() ||
          !is_supported_opcode(t.opcode) && !is_dms_request(t.opcode));
endfunction
