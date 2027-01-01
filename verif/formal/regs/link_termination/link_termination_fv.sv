// Receiver termination of both dies, from the register bus to the PHY. It
// depends on the data rate, so software keeps one bit per rate and die, and the
// PHY gets the bit of the current rate. Software also reads the PHY's sideband
// fault flags here.

module link_termination_fv (
  input logic clk,
  input logic rst,
  input logic link_rst,
  input logic req_valid,
  input logic req_ready,
  input logic req_read,
  input logic [9:0] req_index,
  input logic [31:0] req_data,
  input logic [3:0] req_mask,
  input logic rsp_valid,
  input logic rsp_ready,
  input logic [31:0] rsp_data,
  input logic [3:0] rate,
  input logic rx_term_control,
  input logic rx_term_status,
  input logic rx_term_enable,
  input logic remote_rx_terminated,
  input logic [6:0] sb_faults
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // This build terminates 12, 48 and 64 GT/s, which are rate codes 2, 6 and 7
  localparam logic [7:0] BUILT_TABLE = 8'b1100_0100;

  // Byte offsets 0x38 and 0x3C, by word
  localparam logic [9:0] SWITCH_WORD = 10'h38 >> 2;
  localparam logic [9:0] TABLES_WORD = 10'h3C >> 2;

  wire req_accepted = req_valid && req_ready;
  wire write_accepted = req_accepted && !req_read;
  wire read_answered = req_accepted && req_read && rsp_valid;

  // Last written tables, reset to the build's map. Table 0 is local and
  // table 1 remote.
  logic [1:0][7:0] rate_tables;
  logic remote_termination_on;
  for (genvar i = 0; i < 2; i++) begin : g_table
    always_ff @(posedge clk) begin
      if (rst) rate_tables[i] <= BUILT_TABLE;
      else if (write_accepted && req_index == TABLES_WORD && req_mask[i]) begin
        rate_tables[i] <= req_data[8*i +: 8];
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst) remote_termination_on <= 1'b1;
    else if (write_accepted && req_index == SWITCH_WORD && req_mask[0]) begin
      remote_termination_on <= req_data[0];
    end
  end

  // LTSM gives only the eight existing rates
  wire rate_is_legal = rate <= 4'd7;

  ////////////////
  // Assertions //
  ////////////////
  // The local Receivers terminate at the rates of the local table, unless PHY
  // Control disables termination
  assert_link_termination_local_alone_terminated: assert property (
      rate_is_legal |->
          rx_term_enable == (rx_term_control && rate_tables[0][rate[2:0]])
  );

  // PHY Status reports the value that the PHY received
  assert_link_termination_status_reports_enable: assert property (
      rx_term_status == rx_term_enable
  );

  // Remote Receivers follow the remote table, unless software disables them
  assert_link_termination_remote_alone_terminated: assert property (
      rate_is_legal |->
          remote_rx_terminated == (remote_termination_on &&
          rate_tables[1][rate[2:0]])
  );

  assert_link_termination_tables_read_back: assert property (
      read_answered && req_index == TABLES_WORD |->
          rsp_data == {16'h0, rate_tables}
  );

  assert_link_termination_switch_read_back: assert property (
      read_answered && req_index == SWITCH_WORD |->
          rsp_data[0] == remote_termination_on
  );

  // Every access is answered
  assert_link_termination_request_answered: assert property (
      req_valid && rsp_ready |-> req_ready && rsp_valid
  );

  // Full reset restores the build's map
  assert_link_termination_reset_restores_built_tables: assert property (
      disable iff (1'b0)
      $past(rst) && rate_is_legal |->
        rx_term_enable == (rx_term_control && BUILT_TABLE[rate[2:0]]) &&
        remote_rx_terminated == BUILT_TABLE[rate[2:0]]
  );

  ////////////
  // Covers //
  ////////////
  for (genvar r = 0; r < 8; r++) begin : g_rate
    // Each die terminated alone at this rate
    cover_link_termination_local_alone_terminated: cover property (
        rate == 4'(r) && rx_term_enable && !remote_rx_terminated
    );

    cover_link_termination_remote_alone_terminated: cover property (
        rate == 4'(r) && !rx_term_enable && remote_rx_terminated
    );
  end

  // PHY Control disables local termination at a rate of the table
  cover_link_termination_turned_off_by_phy_control: cover property (
      rate_is_legal && rate_tables[0][rate[2:0]] && !rx_term_control &&
          !rx_term_enable
  );

  cover_link_termination_rate_change_turns_remote_on: cover property (
      !remote_rx_terminated ##1 remote_rx_terminated && $stable(rate_tables) &&
        $stable(remote_termination_on)
  );

  // Both tables survive a Link reset
  cover_link_termination_tables_kept_over_link_reset: cover property (
      write_accepted && req_index == TABLES_WORD && req_mask == '1 &&
        req_data[15:0] == 16'hA53C ##1 link_rst ##1 rate_tables == 16'hA53C &&
        rate == 4'd5 && rx_term_enable && remote_rx_terminated
  );

  /////////////////////
  // Sideband faults //
  /////////////////////
  // Byte offset 0x90, by word. Each bit is the PHY's own flag for that fault,
  // the rest of the word reads 0, and a write changes nothing.
  localparam logic [9:0] FAULTS_WORD = 10'h90 >> 2;

  assert_link_termination_fault_flags_read: assert property (
      read_answered && req_index == FAULTS_WORD |->
          rsp_data == {25'h0, sb_faults}
  );
  for (genvar i = 0; i < 7; i++) begin : g_fault
    cover_link_termination_each_fault_alone: cover property (
        read_answered && rsp_ready && req_index == FAULTS_WORD &&
            rsp_data == 32'h1 << i
    );
  end

  cover_link_termination_fault_write_ignored: cover property (
      write_accepted && req_index == FAULTS_WORD && req_mask == '1 &&
          req_data == '0 &&
        sb_faults == '1
            ##1 read_answered && req_index == FAULTS_WORD && rsp_data[6:0] == '1
  );

endmodule

bind LinkTerminationView link_termination_fv u_fv (.*);
