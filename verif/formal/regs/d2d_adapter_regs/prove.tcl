# Adapter's logic in front of the error registers is deep. Its one event per
# PHY pulse is proven with the Adapter in place, and then its pins to the
# registers are cut, so that errors can arrive at any time.
set of_errors [get_property_list -include {name *.u_errors.*}]
set about_adapter {}
lappend about_adapter {*}[get_property_list \
  -include {name *.assert_error_register_phy_pulse_counts_once}]
if {[llength $about_adapter] != 1} { error "a rule on the Adapter is missing" }
prove -property $about_adapter
foreach p $about_adapter {
  if {[get_status $p] ne "proven"} { error "$p isn't proven" }
}
# Adapter also takes part in bringing the Link down, so these rules keep the
# Adapter uncut
set takes_down [get_property_list -include {name *.g_down*}]
if {[llength $takes_down] != 9} { error "a rule on the Link is missing" }
# Header Log 1 needs a refused mailbox access, the longest path, so these covers
# run last without cuts
set slow {}
foreach p $of_errors {
  set slow_covers [join {{\.cover_error_register_header_log_1_written$}
    {\[[56]\]\.cover_error_register_(nonzero|remote)_read$}} |]
  if {[regexp $slow_covers $p]} {
    lappend slow $p
  }
}
if {[llength $slow] != 5} { error "a cover of Header Log 1 is missing" }
# Covers of each error cause need the whole Adapter too
set from_cause [get_property_list -include {name *.cover_error_register_from_*}]
if {[llength $from_cause] != 18} { error "a cover of an error is missing" }
lappend slow {*}$from_cause
# Far covers, reached in steps that form one trace from reset
set far {}
foreach n {{u_capability_logs\.cover_capability_log_cleared_and_set_again}
    {u_mailbox\.(cover_mailbox_read_64|g_status\[3\]\.g_used\.cover_mailbox_each_status)}} {
  set found {}
  foreach p [get_property_list -include {type cover}] {
    if {[regexp "\\.$n\$" $p]} { lappend found $p }
  }
  lappend far $found
  foreach p $found { if {$p ni $slow} { lappend slow $p } }
}
if {[llength [concat {*}$far]] != 3} { error "a far cover is missing" }
# What is proven with the sideband's port cut as well, further down
set at_port {\.assert_(register_word|training_setup|phy_control)_}
append at_port {|\.assert_error_register_(remote_read|first_)}
append at_port {|\.assert_(phy_capability|link_capability)_sideband_}
set rules {}
foreach p $of_errors {
  if {[regsub {:precondition1$} $p {}] ni $about_adapter &&
      $p ni $takes_down && $p ni $slow && ![regexp $at_port $p]} {
    lappend rules $p
  }
}
set error_pins {
  linkState phyFatalError phyNonFatalError phyCorrError invalidParamExchange
  adapterTimeout_valid adapterTimeout_bits_enc adapterTimeout_bits_lsmResponse
  remoteRegAccessTimeout sideband_fdiRxQueuesFull sideband_rdiRxQueuesFull
  sideband_parityErrEvent sideband_invalidRoute sideband_errMsgFatal
  sideband_errMsgNonFatal sideband_errMsgCorrectable
}
if {[info exists DEFINES] && "HAS_FLIT_FORMATS" in $DEFINES} {
  lappend error_pins flit_lostFlit flit_crcError flit_retryCorrected \
    flit_retryBroken flit_parityStatus_laneErrors
}

# Sideband request takes long to cross the Adapter, and these rules hold for
# any request, so the Adapter's pins are cut. Their covers and preconditions
# keep the Adapter, to show that the stimulus is reachable.
set at_port_rules {}
foreach p [get_property_list -include {type assert}] {
  if {[regexp $at_port $p]} { lappend at_port_rules $p }
}
task -create port -set -copy [concat $at_port_rules $about_adapter] \
  -copy_assumes -copy_stopats
foreach p $about_adapter {
  assume -from_assert port::[regsub {^[^:]*::} $p {}]
}
set adapter_pins [concat $error_pins {
  sidebandRegTarget_req_valid sidebandRegTarget_req_bits_write
  sidebandRegTarget_req_bits_is64 sidebandRegTarget_req_bits_logicalOffset
  sidebandRegTarget_req_bits_be sidebandRegTarget_req_bits_wdata
  sidebandRegTarget_req_bits_remote sidebandRegTarget_resp_ready
  sideband_advCapAdapter_valid sideband_advCapAdapter_bits
  mailboxSideband_req_ready mailboxSideband_resp_valid
  mailboxSideband_resp_bits_status mailboxSideband_resp_bits_rdata
  mailboxSideband_resp_bits_header mailboxSideband_resp_bits_headerValid
  rdiState paramExchSuccess
}]
foreach pin $adapter_pins { stopat dut.io_regs_$pin }
prove -task port
task -set <embedded>

task -create errors -set -copy [concat $rules $about_adapter] \
  -copy_assumes -copy_stopats
foreach p $about_adapter {
  assume -from_assert errors::[regsub {^[^:]*::} $p {}]
}
foreach pin $error_pins { stopat dut.io_regs_$pin }
prove -task errors
task -set <embedded>
foreach p $rules { set result_task($p) errors }
foreach p $at_port_rules {
  set result_task($p) port
  lappend rules $p
}

# Queue overflow is deep, so both queues may report one at any time. The
# overflow covers then only show that its rule is not vacuous.
set at_down {}
foreach p $takes_down {
  if {[regexp {\[1\]|\.assert_error_register_link_goes_down$} $p]} { lappend at_down $p }
}
if {[llength $at_down] != 5} { error "a rule on the Link is missing" }
task -create down -set -copy $at_down -copy_assumes -copy_stopats
foreach side {fdi rdi} { stopat dut.d2dSideband.io_regs_${side}RxQueuesFull }
prove -task down
task -set <embedded>
foreach p $at_down {
  set result_task($p) down
  lappend rules $p
}

# Tracked write data is followed from the receiver outputs, so the queues
# before them are cut. The helper states that each queue entry and mailbox
# context holds the value only if it came from that side. No engine finds this
# on its own, as it compares two free words.
set sb dut.d2dSideband
set from $sb.u_origin
set queue $sb.sidebandChannel.layerOutBuffer
set mailbox $sb.mailbox
set kept {}
foreach i {0 1} {
  set there "($queue.enq_ptr_value != $queue.deq_ptr_value ?\
    $queue.deq_ptr_value == $i : $queue.maybe_full)"
  set word $queue.ram_ext.Memory\[$i\]
  lappend kept "(!($there && $word\[128:65\] == $from.watched) ||\
    ($word\[0\] ? $from.from_fdi : $from.from_rdi))"
}
foreach i {0 1 2 3 4} side {rdi rdi rdi rdi fdi} {
  lappend kept "(!($mailbox.ctxValid_$i && $mailbox.ctxWrite_$i &&\
    $mailbox.ctxWdata_$i == $from.watched) || $from.from_$side)"
}
# Holds in every step, not only at a clock edge, so that it is inductive. The
# first edge is in reset.
assert -name h_origin "!u_fv.clock_edge_seen || [join $kept { && }]"
set origin [get_property_list -include {type assert name *u_origin.assert_*}]
if {[llength $origin] != 2} { error "a rule on the requester is missing" }
task -create origin -set -copy [concat h_origin $origin] \
  -copy_assumes -copy_stopats
foreach side {fdi rdi} {
  foreach pin {valid bits} {
    stopat $sb.sidebandChannel._${side}IntfNode_io_rxOut_$pin
  }
}
prove -property origin::h_origin -engine_mode Hp -time_limit 10m
prove -task origin -with_proven -time_limit 10m
task -set <embedded>
foreach p [concat <embedded>::h_origin $origin] {
  set result_task($p) origin
  lappend rules $p
}

# Mailbox send and read data depend on the registers only, but responses must be
# pending at the Adapter, which is proven with it in place
set owed [get_property_list -include {name *.u_mailbox.assert_mailbox_resp_only_when_pending}]
set mailbox_rules {}
foreach p [get_property_list -include {type assert}] {
  set slow_checks [join {{\.assert_mailbox_(read_value} write_data_from_registers
    {request_header_from_registers)$}} |]
  if {[regexp $slow_checks $p]} {
    lappend mailbox_rules $p
  }
}
if {[llength $owed] != 1 || [llength $mailbox_rules] != 3} {
  error "a rule on the mailbox is missing"
}
prove -property $owed
if {[get_status [lindex $owed 0]] eq "proven"} {
  task -create mailbox -set -copy [concat $mailbox_rules $owed] \
    -copy_assumes -copy_stopats
  assume -from_assert mailbox::[regsub {^[^:]*::} [lindex $owed 0] {}]
  foreach pin $adapter_pins { stopat dut.io_regs_$pin }
  set here {}
  foreach p $mailbox_rules { lappend here mailbox::[regsub {^[^:]*::} $p {}] }
  prove -property $here
  task -set <embedded>
  foreach p $mailbox_rules {
    set result_task($p) mailbox
    lappend rules $p
  }
}

set rest {}
foreach p [get_property_list -include {type {assert cover}}] {
  if {$p ni $rules && $p ni $slow} { lappend rest $p }
}
# Limit keeps one open cover from blocking the script, and an open rule then
# reports undetermined
prove -property $rest -time_limit 90m
set at "@(posedge clk) disable iff (dom_rst)"
set lsm dut.linkManager
set rdi_up "rdi_plStateSts == 4'h1"
set exchanged "$rdi_up && dut.io_regs_paramExchSuccess"
# Log is written, read, cleared and written again on the next Link
set log "u_capability_logs.log\[0\]"
set gone "$log == '0"
set clean "$rdi_up && !$sb.io_linkReset_0 && !$sb.io_linkErrorOut_0"
# Read of 64 bits is sent, and its response arrives with the same tag
set reads "$clean && u_mailbox.busy && !u_mailbox.is_write &&
  u_mailbox.is_64_bit"
set out "$reads && $mailbox.requesterState == 3'd3 &&
  (($mailbox.tagsOut >> $mailbox.requestTag) & 32'd1) != '0"
set rx $sb.sidebandChannel.rdiIntfNode.deserializer
set head "$rx.dataReg_0\[5:0\] == 6'h19 &&
  $rx.dataReg_0\[21:14\] == $mailbox.requestBe &&
  $rx.dataReg_0\[26:22\] == $mailbox.requestTag &&
  $rx.dataReg_0\[31:29\] == 3'd1 && $rx.dataReg_1\[2:0\] == '0"
set number 0
foreach goal $far ways [list \
    [list u_capability_logs.caps_sent \
      "$log != '0 && !u_capability_logs.caps_sent" \
      "($log & u_capability_logs.clears\[0\]) != '0" \
      "$gone && $exchanged" \
      "$gone && rdi_plStateSts inside {4'h9, 4'hA, 4'hC}" \
      "$gone && rdi_plStateSts == 4'h0" "$gone && $clean" \
      "$gone && $clean && $lsm.initSM.advCapQueued"] \
    [list $reads "$reads && $mailbox.requesterState inside {3'd2, 3'd3}" \
      "$reads && $mailbox.requesterState == 3'd3" $out \
      "$out && !$rx.inProgress" \
      "$out && $rx.headerIn && !$rx.io_headerError_0 && $head"]] {
  set from {}
  foreach way $ways {
    set name waypoint_[incr number]
    cover -name $name "$at $way"
    prove -property $name {*}$from -time_limit 15m
    # Step that isn't found is not a result, as the goal itself is judged
    # below
    if {[get_status $name] ne "covered"} { cover -remove $name; break }
    set from [list -from $name]
  }
  prove -property $goal {*}$from -time_limit 15m
}
# Remaining covers are deeper still and need their own scenarios
source [file dirname [info script]]/prove_far.tcl
set left {}
foreach p $slow { if {![info exists result_task($p)]} { lappend left $p } }
prove -property $left -time_limit 45m
