// Numbers and fields of Retry as the spec has them. A flit is numbered 1 to
// 255, and 0 is no number.

package spec_retry_pkg;

  typedef logic [7:0] number_t;
  localparam int LAST_NUMBER = 255;

  // What the number in a header is
  typedef enum logic [1:0] {
    EXPLICIT = 2'b00, ACK = 2'b01, NAK = 2'b10, NO_COMMAND = 2'b11
  } command_t;

  localparam int MAX_UNACKNOWLEDGED = 127;
  localparam int TIMEOUT_FLITS = 375;
  localparam int HANDSHAKE_EXPLICIT = 9;
  localparam int HANDSHAKE_ACKS = 3;
  localparam int HANDSHAKE_FLITS = 128;
  localparam int NAKS_IN_A_ROW = 3;

  // Numbers run in a ring of 255, so this gives the position in it, counted
  // from 0
  function automatic int place_of(number_t n);
    return int'(n) - 1;
  endfunction
  function automatic number_t plus(number_t n, int steps);
    int p = place_of(n) + steps;
    return number_t'((p >= LAST_NUMBER ? p - LAST_NUMBER : p) + 1);
  endfunction
  function automatic number_t previous(number_t n);
    return n == 1 ? number_t'(LAST_NUMBER) : n - 1'b1;
  endfunction

  // How far `to` is ahead of `from`
  function automatic int ahead(number_t from, number_t to);
    int d = place_of(to) - place_of(from);
    return d < 0 ? d + LAST_NUMBER : d;
  endfunction

  // The two header bytes with Retry, the first one in the low bits
  function automatic command_t command_of(logic [15:0] header);
    return command_t'(header[13:12]);
  endfunction
  function automatic number_t number_of(logic [15:0] header);
    return {header[3:0], header[11:8]};
  endfunction
  function automatic logic [15:0] retry_header(
      logic [7:0] from_protocol, logic [1:0] command, number_t number);
    return {2'b00, command, number[3:0], from_protocol[7:6], 2'b00,
            number[7:4]};
  endfunction

endpackage
