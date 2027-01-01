// Collects sideband packets. A packet is 64 bits sampled on falling clock
// edges, with the clock parked between packets.
class sb_monitor extends uvm_monitor;
  localparam int PACKET_BITS = 64;

  // Sideband runs at 800 MT/s at every rate of the mainband
  localparam realtime BIT_TIME = 1250ps;

  // Clock is parked if it has no edge for this many bits
  localparam int PARKED_BITS = 2;
  localparam logic [63:0] CLOCK_PATTERN = {32{2'b01}};

  // Low between two packets, and between a header and its data
  localparam int REST_BITS = 32;

  // Tolerance for a slightly inaccurate reference, in bits
  localparam real CLOSE_BITS = 0.1;

  link_agent_cfg cfg;
  uvm_analysis_port #(sb_packet) ap;

  // Pattern that starts a training, which isn't a packet
  uvm_analysis_port #(sb_packet) pattern_ap;

  // Packets that lost their data in a reset and are completed by the pattern
  // that follows. The other die can't distinguish such a packet from a whole
  // one and has to act on it.
  uvm_analysis_port #(sb_packet) mended_ap;
  int unsigned patterns_seen;

  local realtime     last_rise;
  local real         least_rest;
  local int unsigned rests;
  local int unsigned short_patterns;

  `uvm_component_utils(sb_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap         = new("ap", this);
    pattern_ap = new("pattern_ap", this);
    mended_ap  = new("mended_ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    sb_packet    packet;
    logic [63:0] bits;
    realtime     start;
    bit          whole;

    // Last bits collected belong to a new packet
    bit          kept;
    fork
      watch_rest();
    join_none
    forever begin
      if (!kept) collect(bits, start, whole);
      kept = 0;
      if (!whole) continue;
      if (bits === CLOCK_PATTERN || bits === ~CLOCK_PATTERN) begin
        patterns_seen++;
        `uvm_info("sb_pattern", $sformatf("0x%0h, began at %0.2f ns", bits,
                                          start / 1ns), UVM_HIGH)
        pattern_ap.write(pattern_at(bits, start));
        continue;
      end
      packet            = sb_packet::type_id::create("packet");
      packet.header     = bits;
      packet.start_time = start;
      if (packet.has_data()) begin
        collect(bits, start, whole);

        // Reset between the two removed the data. The pins show this, as the
        // die restarts with the pattern, which differs from every packet.
        if (cfg.was_cut(packet.start_time) && !cfg.was_cut(start) && whole &&
            (bits === CLOCK_PATTERN || bits === ~CLOCK_PATTERN)) begin
          cfg.broken_packets++;
          `uvm_info("sb_broken", $sformatf(
            "a reset cut %s, header 0x%0h has no data",
            packet.msg_name(), packet.header), UVM_LOW)
          packet.data = bits;
          if (packet.parity_ok()) mended_ap.write(packet);
          kept = 1;
          continue;
        end
        packet.data = bits;
        if (!whole) begin
          if (!cfg.was_cut(packet.start_time))
            `uvm_error("sb_cut", $sformatf(
              "expected all data of %s, header 0x%0h, the clock stopped within",
              packet.msg_name(), packet.header))
          continue;
        end
      end
      if ($isunknown(packet.header))
        `uvm_error("sb_x", $sformatf("unknown bits in header 0x%0h",
                                     packet.header))
      else if (packet.is_message() && !packet.parity_ok() &&
               cfg.was_cut(packet.start_time)) begin
        cfg.broken_packets++;
        `uvm_info("sb_broken", $sformatf(
          "a reset cut %s, what arrives is header 0x%0h with data 0x%0h",
          packet.msg_name(), packet.header, packet.data), UVM_LOW)
        continue;
      end else if (cfg.wrong_by_test > 0 && packet.is_message() &&
                   !packet.parity_ok()) begin
        cfg.wrong_by_test--;
        continue;
      end else if (packet.is_message() && !packet.control_parity_ok())
        `uvm_error("sb_parity_control", $sformatf(
          "control parity is wrong in header 0x%0h", packet.header))
      else if (packet.is_message() && !packet.data_parity_ok())
        `uvm_error("sb_parity_data", $sformatf(
          "data parity is wrong in header 0x%0h with data 0x%0h", packet.header,
          packet.data))
      `uvm_info("sideband_packet", packet.convert2string(), UVM_HIGH)
      ap.write(packet);
    end
  endtask

  // Within a packet two rising edges are one bit apart. The last bit is
  // followed by idle time, unless a reset or the testbench cut the packet
  // short.
  local function void check_time(realtime apart);
    real bits = apart / BIT_TIME;
    if (last_rise == 0 || cfg.was_cut(last_rise) || cfg.link_vif.sb_dead) return;
    if (bits < PARKED_BITS) begin
      if (bits < 1.0 - CLOSE_BITS || bits > 1.0 + CLOSE_BITS)
        `uvm_error("sb_bit_time", $sformatf(
          "expected %0.3f ns for a sideband bit, actual %0.3f ns",
          BIT_TIME / 1ns, apart / 1ns))
      return;
    end
    rests++;
    if (rests == 1 || bits - 1.0 < least_rest) least_rest = bits - 1.0;
    if (bits - 1.0 < REST_BITS - CLOSE_BITS)
      `uvm_error("sideband_idle", $sformatf(
        "expected %0d bits low before the next sideband packet, actual %0.1f",
        REST_BITS, bits - 1.0))
  endfunction

  // Data is low between two packets as well. It may lead the clock by less
  // than a bit.
  local task watch_rest();
    forever begin
      @(posedge cfg.link_vif.rx_sb_data);
      if ($realtime - last_rise > PARKED_BITS * BIT_TIME) begin
        realtime rose = $realtime;
        #(BIT_TIME);
        if (last_rise < rose && last_rise > 0 && !cfg.was_cut(rose))
          `uvm_error("sb_rest_level", $sformatf(
            "expected the sideband data low without a packet, high at %0.3f ns",
            rose / 1ns))
      end
    end
  endtask

  function void report_phase(uvm_phase phase);
    if (rests > 0)
      `uvm_info("sideband_idle", $sformatf(
        "%0d idle times of the sideband, %0.1f bits at least", rests, least_rest),
        UVM_LOW)
    if (short_patterns > 0)
      `uvm_info("sb_short", $sformatf(
        "%0d words of the training's pattern without their end",
        short_patterns), UVM_LOW)
  endfunction

  local function sb_packet pattern_at(logic [63:0] bits, realtime start);
    sb_packet pattern = sb_packet::type_id::create("pattern");
    pattern.header     = bits;
    pattern.start_time = start;
    return pattern;
  endfunction

  // Parked clock marks the end of a packet, so a short packet can't shift
  // the following ones
  local task collect(
    output logic [63:0] bits, output realtime start, output bit whole
  );
    int count  = 1;
    bit parked = 0;

    // Sampling thread writes only to this variable, as the thread may be
    // ended early
    logic value;
    sample(bits[0]);
    start = $realtime;
    while (count < PACKET_BITS && !parked) begin
      fork begin
        fork
          sample(value);
          begin
            #(PARKED_BITS * BIT_TIME);
            parked = 1;
          end
        join_any
        disable fork;
      end join
      if (!parked) bits[count++] = value;
    end
    whole = !parked;
    if (!whole) judge_short(bits, count, start);
  endtask

  // Die that gives up its training may stop within the pattern. A packet may
  // lose its end only by a reset. Until the first pattern the pins can still
  // change with the reset.
  local function void judge_short(
    logic [63:0] bits, int count, realtime start
  );
    if (patterns_seen == 0 || cfg.was_cut(start) || cfg.link_vif.sb_dead) return;
    for (int i = 1; i < count; i++)
      if (bits[i] === bits[i-1]) begin
        `uvm_error("sb_short", $sformatf(
          "expected whole packets, the clock stopped after %0d bits, 0x%0h",
          count, bits & ((64'd1 << count) - 1)))
        return;
      end
    short_patterns++;
  endfunction

  // Wait for a rising edge first prevents that a clock leaving an unknown
  // level counts as a bit
  local task sample(output logic value);
    @(posedge cfg.link_vif.rx_sb_clk);
    check_time($realtime - last_rise);
    last_rise = $realtime;
    @(negedge cfg.link_vif.rx_sb_clk);
    value = cfg.link_vif.rx_sb_data;
  endtask
endclass
