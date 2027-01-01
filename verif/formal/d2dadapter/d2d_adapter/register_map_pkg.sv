// Maps a register address on the sideband to the register block. The bases and
// sizes are those of the build, as {base, size} for each locator.

package register_map_pkg;

  localparam int LOCATORS = 4;
  localparam logic [LOCATORS-1:0][1:0][23:0] LOCATOR_MAP = {
    {24'h0, 24'h0}, {24'h0, 24'h0}, {24'h0, 24'h0}, {24'h1000, 24'h2000}};
  localparam int BYTES_64 = 8, BYTES_32 = 4;

  function automatic logic in_map(logic is_config, logic is_64,
                                  logic [23:0] addr);
    logic [23:0] size;
    size = LOCATOR_MAP[addr[21:20]][0];
    if (is_config) return addr[23:20] == '0;
    return addr[23:22] == '0 &&
      25'(addr[19:0]) + 25'(is_64 ? BYTES_64 : BYTES_32) <= 25'(size);
  endfunction
  function automatic logic [23:0] offset_of(logic is_config,
                                            logic [23:0] addr);
    return is_config ? 24'(addr[11:0]) :
      LOCATOR_MAP[addr[21:20]][1] + 24'(addr[19:0]);
  endfunction

endpackage
