new_project $::env(CDC_NAME)_cdc -projectwdir . -force
read_file -type sourcelist files.f
read_file -type sgdc $::env(CDC_SGDC)
set_option top $::env(CDC_TOP)
set_option enableSV12 yes
set_option language_mode verilog
set_option allow_module_override yes
current_methodology $::env(SPYGLASS_HOME)/GuideWare/latest/block/rtl_handoff
current_goal cdc/cdc_setup_check -top $::env(CDC_TOP)
run_goal
current_goal cdc/cdc_verify_struct -top $::env(CDC_TOP)
run_goal
save_project
exit -force
