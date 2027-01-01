// 256B flit formats as the spec draws them, byte by byte

package spec_flit_pkg;

  localparam int FLIT_BYTES = 256;
  localparam int HALF_BYTES = 128;

  // Spec's numbers. A format is given as the bit of its number, and no bit
  // is Raw Format.
  localparam int FLIT_68B = 2;
  localparam int END_HEADER = 3;
  localparam int START_HEADER = 4;
  localparam int LAT_OPT = 5;
  localparam int LAT_OPT_OPTIONAL = 6;
  typedef logic [6:0] format_t;

  function automatic bit is_format_built(format_t format, int built);
    return $onehot0(format) && (format & ~7'(built)) == '0;
  endfunction

  function automatic logic halves_alone(format_t format);
    return format[LAT_OPT] || format[LAT_OPT_OPTIONAL];
  endfunction

  function automatic int header_byte(int f);
    return f == END_HEADER ? 236 : 0;
  endfunction

  function automatic bit is_reserved(int f, int b);
    case (f)
      END_HEADER, START_HEADER: return b >= 242 && b <= 251;
      LAT_OPT: return b >= 122 && b <= 125 || b >= 244 && b <= 253;
      default: return 0;
    endcase
  endfunction

  function automatic bit is_crc(int f, int b);
    case (f)
      END_HEADER, START_HEADER: return b >= 252;
      default: return b == 126 || b == 127 || b >= 254;
    endcase
  endfunction

  // Header of a Streaming flit on Stack 0 without Retry. The Protocol Layer
  // supplies the two bits that distinguish its flits from a NOP.
  function automatic logic [15:0] header_sent(logic [7:0] from_protocol);
    return {8'h00, from_protocol[7:6], 6'h00};
  endfunction

  function automatic logic is_nop(logic [15:0] header);
    return header[7:6] == 2'b00;
  endfunction

  // Streaming flits and NOPs have type 0, and there is one stack
  function automatic logic is_undefined(logic [15:0] header);
    return header[15:14] != 2'b00 || !is_nop(header) && header[5];
  endfunction

endpackage
