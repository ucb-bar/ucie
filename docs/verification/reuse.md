# UVM agents in another testbench

The agents below, in `verif/uvm/agents/`, drive and check the interfaces of the UCIe 3.0
specification. They contain nothing specific to this controller and fit the testbench of another
PHY, Adapter or Protocol Layer.

- [Agents](#agents)
- [Integration](#integration)
- [Settings](#settings)
- [Results](#results)
- [Limits](#limits)
- [Simulators](#simulators)

## Agents

| Agent | Plays | Checks | Design under test |
|---|---|---|---|
| `rdi` | Adapter or PHY | State changes, stalls, clock and wake handshakes, data, configuration bus | PHY, Adapter |
| `fdi` | Protocol Layer or Adapter | Same as `rdi`, and the receiver handshake `pl_rx_active_req` / `lp_rx_active_sts` | Adapter, Protocol Layer |
| `sideband` | Remote die, on the serial pins or as whole packets | Framing, parity, gaps, credits, one response per request | Any block with a sideband |
| `register_bus` | Software, on a TileLink port | None | Register block |

Other packages:

| Folder | Contents |
|---|---|
| `common` | Rule reports and injected faults. Required by all agents |
| `layer` | Base classes of `rdi` and `fdi`. Required by both |
| `link_registers` | UVM register model of the UCIe Link registers |

The other folders belong to one testbench of this repository. `control`, `mainband`, `phy`,
`phy_port` and `remote` are for `logical_phy`, and `protocol_user` is for `protocol_layer`.

The `rdi`, `fdi` and `sideband` agents can also be passive. They then only monitor, and check both
sides of the interface.

## Integration

> [!IMPORTANT]
> Run `make test TB=tb_selftest` in the target simulator first. It runs the agents against each
> other and tests the checkers with injected faults.

Example for an Adapter, in which the `rdi` agent plays the PHY. Paths are relative to `verif/uvm/`.

1. **Compile the packages** in this order:

   ```
   +incdir+agents/common
   +incdir+agents/sideband
   +incdir+agents/layer
   +incdir+agents/rdi
   agents/common/agent_common_pkg.sv
   agents/sideband/sideband_packet_pkg.sv
   agents/sideband/sideband_serial_if.sv
   agents/sideband/sideband_parallel_if.sv
   agents/sideband/sideband_agent_pkg.sv
   agents/layer/layer_types_pkg.sv
   agents/layer/layer_agent_pkg.sv
   agents/rdi/rdi_if.sv
   agents/rdi/rdi_agent_pkg.sv
   ```

   `rdi` and `fdi` need the `sideband` packages, as their configuration bus carries its packets.

2. **Connect the interface** in the top module. The signals have the names of the specification. Tie
   those that the design does not have to 0.

   ```systemverilog
   rdi_if rdi (
     .clock (clock),
     .reset (reset),
     .transmit_clock (),   // open if the design has one clock
     .receive_clock ()
   );

   assign rdi.lp_state_req = dut_lp_state_req;   // driven by the Adapter
   assign dut_pl_state_sts = rdi.pl_state_sts;   // driven by the agent

   initial begin
     uvm_config_db #(virtual rdi_if)::set(null, "*.phy*", "vif", rdi);
     run_test();
   end
   ```

3. **Create the agent** in the `build_phase` of the env:

   ```systemverilog
   rdi_config cfg = rdi_config::type_id::create("cfg");
   cfg.role = LayerRoleLower;   // plays the PHY. LayerRoleUpper plays the Adapter
   cfg.data_bytes = 64;
   uvm_config_db #(layer_config)::set(this, "phy", "cfg", cfg);
   phy = rdi_agent::type_id::create("phy", this);
   ```

   For a passive agent, set `cfg.is_active = UVM_PASSIVE`.

4. **Start a sequence** in the test:

   ```systemverilog
   rdi_random_phy_sequence traffic = rdi_random_phy_sequence::type_id::create("traffic");
   if (!traffic.randomize()) `uvm_fatal("RANDOMIZE", "traffic")
   traffic.start(env.phy.sequencer);
   ```

   | Agent | Random traffic | Directed |
   |---|---|---|
   | `rdi` | `rdi_random_phy_sequence`, `rdi_random_adapter_sequence` | `rdi_state_sequence`, `rdi_data_sequence`, `rdi_packet_sequence` |
   | `fdi` | `fdi_random_adapter_sequence`, `fdi_random_protocol_sequence` | `fdi_state_sequence`, `fdi_data_sequence`, `fdi_packet_sequence` |
   | `sideband` | `sideband_random_sequence` | `sideband_message_sequence`, `sideband_register_sequence` |

5. **Answer the sideband**, if the design has one. `sideband_remote_sequence` answers all its
   requests until the end of the test. Start it in parallel with the other sequences:

   ```systemverilog
   sideband_remote_sequence remote = sideband_remote_sequence::type_id::create("remote");
   fork
     remote.start(env.m_remote_agent.sequencer);
   join_none
   ```

   The `sideband` agent has one `sideband_serial_if` per direction, `from_remote_vif` and
   `to_remote_vif`. Its `unit_clock` has one period per bit.

Complete examples are `testbenches/rdi_controller` (Adapter and remote die) and
`testbenches/d2d_adapter` (all agents).

## Settings

Fields of `rdi_config` and `fdi_config`:

| Field | Default | Description |
|---|---|---|
| `role` | `LayerRoleUpper` | Side that the agent plays |
| `is_active` | `UVM_ACTIVE` | `UVM_PASSIVE` only monitors |
| `data_bytes` | 64 | Width of the data bus in bytes |
| `config_width` | 32 | Width of the configuration bus in bits. More than 32 also requires a larger `CONFIG_WIDTH_MAX` in `layer_types_pkg.sv` |
| `upper_config_credits`, `lower_config_credits` | 4 | Credits of the configuration bus for each side |
| `has_separate_clocks` | 0 | 1 if each data direction has its own clock |
| `has_retimer_pins` | 1 | 0 if the design has no Retimer credit pins |
| `linkerror_residency` | 16,000,000 | Minimum time in LinkError in clock cycles, 16 ms at 1 GHz. A smaller value shortens the simulation |

Fields of `sideband_config`:

| Field | Default | Description |
|---|---|---|
| `register_credits` | 4 | Register requests that the remote die may have open |
| `response_limit` | 0 | Maximum time for a response of the design. 0 disables the check |
| `pm_response_limit` | 0 | Same, for power management requests |

## Results

A violated rule is a `UVM_ERROR` with the name of the rule as its ID, such as
`rdi_layer_stall_acknowledge_at_flit_end`. At the end of the run, `rule_count` lists how often each
rule was evaluated and violated. [running_tests.md](running_tests.md#reading-a-log) describes the
messages.

Analysis ports for a scoreboard:

| Port | Agent | Item |
|---|---|---|
| `flit_port` | `rdi`, `fdi` | `layer_flit`, one Flit of data |
| `packet_port` | `rdi`, `fdi`, `sideband` | `sideband_packet`, one message or register access |
| `event_port` | `rdi`, `fdi` | `layer_event`, one change of a state or handshake |

## Limits

- **Raw Format only:** the signals for DLLPs, `pl_flit_cancel` and `lp_corrupt_crc` exist, but
  are not tested with a design.
- **L1 and L2:** the PHY model refuses every request, unless `grants_power_management` is set in
  the member `rdi` of `sideband_remote_sequence`. The states after a grant are only lightly tested.
- **Mainband pins:** no agent for other testbenches. The models in `mainband`, `phy` and `remote`
  are written for `logical_phy` and an x16 Standard Package module.

## Simulators

The code follows IEEE 1800 and IEEE 1800.2. It is tested with VCS and Xcelium, each with the
UVM 1.2 library of the simulator.
