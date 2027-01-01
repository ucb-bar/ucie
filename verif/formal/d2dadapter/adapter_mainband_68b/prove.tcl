# retry_tx checks the replayed rows and their hold, so the memory of the buffer
# is cut here
stopat dut.retryTx.buffer_ext.R0_data
# link_parity proves when parity is due and wrong
stopat dut.parityTx.isParity dut.parityRx.isParity dut.parityRx.io_errors
# Rules depend on the relation between the gates and the paths
source $verif_root/formal/flow/in_steps.tcl
set_proofgrid_per_engine_max_jobs 1
prove -property {.*assert_adapter_mainband_inv_registers_match_reference} -regexp -engine_mode {Hp}
# Rules without a bound can't be proven in steps
in_steps [get_property_list -include {type assert} \
  -exclude {name {*assert_adapter_mainband_tx_shut_in_time
    *assert_adapter_mainband_ready_asserted_in_time}}] 3
# Time until parity is in use needs more steps
in_steps [get_property_list -include {name *assert_mainband_parity_setting_applied_in_time}] 9
source $verif_root/formal/d2dadapter/adapter_mainband/reach_errors.tcl
source $verif_root/formal/d2dadapter/adapter_mainband/shut_comes.tcl
prove -property [get_property_list -include {type cover}] \
  -with_proven -engine_mode {Hp Ht N}
