# Register port that would send requests on lp_cfg stays unconnected, by a
# decision of the project. Therefore no request is sent, no credit of the
# Adapter is used and no credit is returned, and a check proves each of these
# claims. The logic behind the port is waived, but only the items that the tool
# proves unreachable or unread.
#
# Receive side of pl_cfg is not part of this waiver. Its parity check and
# the errors it reports work without the port, so the logic they read stays a
# hole, even if it is proven unreachable.

set sideband dut.sidebandChannel
source $verif_root/formal/protocollayer/config_and_status_facts.tcl
# Permitted readers are the two outputs, the checks on them, and the check
# that an invalid packet is not forwarded. That check reads internal signals,
# because no output shows the packet.
set held {^(output fdi_lpCfg(Crd|Vld)?|(assert|assume|cover) .*\mu_config\..*|}
append held {assert .*\mu_received\.assert_protocol_layer_invalid_packet_not_forwarded)$}

# Waives the items of the config path for which the tool finds no reader except
# those in held. All other items stay holes.
proc waive_dropped {inst held why} {
  set ids {}
  set hits {}
  foreach i [concat [cov_list undetectable] [cov_list unchecked]] {
    set d [dict create {*}$i]
    set sigs [cov_item_sigs $d]
    if {![llength $sigs] || ![string match $inst.* [lindex $sigs 0]]} continue
    lappend hits $d
    set who {}
    foreach s $sigs {
      foreach w [cov_readers_of $s] {
        if {![regexp $held $w]} { lappend who $w }
      }
    }
    if {![llength $who]} { lappend ids [dict get $d cid] }
  }
  cov_add_waiver $hits $ids "config path $inst" $why
}
waive_dropped $sideband $held "The register port is unconnected. The tool finds\
  no readers except fdi_lpCfgCrd, held at 0 by assert_fdi_config_no_credit_from_protocol_layer, and \
      fdi_lpCfg\
  with its valid, held at 0 by assert_fdi_config_no_req_without_register_port, and the check\
  assert_protocol_layer_invalid_packet_not_forwarded"

# Items that the measurement does not reach are waived only if they are proven
# unreachable here and have no reader except those in held. Otherwise they stay
# holes. A header with a parity error may have any opcode, so the assumptions on
# complete packets are disabled and those for such headers stay enabled. An item
# that only such a header reaches is a hole of this run, and the reach run
# closes it. The facts are proven first, and each proven fact supports the other
# proofs. An item consists of an id, its type and its signal or condition.
#
# Config path has one clock, so a signal that keeps its value from edge to
# edge never toggles.
proc prove_dead {facts items} {
  foreach t {facts dead} {
    task -create $t -source_task <embedded> -copy_assumes -copy_stopats
    whole_packets_off $t
  }
  set n 0
  foreach f $facts { assert -name facts::f[incr n] $f }
  prove -task facts -time_limit 20m
  set n 0
  foreach f $facts {
    if {[get_status facts::f[incr n]] eq "proven"} {
      assume -name dead::f$n $f
    } else { puts "Not a fact: $f" }
  }
  foreach i $items {
    lassign $i id type what
    if {$type eq "toggle"} {
      assert -name dead::i${id}_low "!$what"
      assert -name dead::i${id}_high "$what"
      assert -name dead::i${id}_same "@(posedge clk) 1 |=> \$stable($what)"
    } else {
      assert -name dead::i${id}_never "!($what)"
    }
  }
  prove -task dead -time_limit 30m
  set dead {}
  foreach p [get_property_list -task dead -include {type assert}] {
    if {[regexp {i(\d+)_(low|high|same|never)$} $p -> id] &&
        [get_status $p] eq "proven"} { lappend dead $id }
  }
  task -set <embedded>
  return [lsort -unique $dead]
}
proc waive_dead {facts held why} {
  set items {}
  set kept 0
  foreach i [concat [cov_list uncovered] [cov_list unprocessed] \
               [cov_list unreachable]] {
    set d [dict create {*}$i]
    set type [dict get $d cover_item_type]
    set what [dict get $d expression]
    if {$type eq "toggle"} { set what [lindex [cov_item_sigs $d] 0] }
    if {![regexp {(dut\.sidebandChannel\.|fdi_lpCfgCrd)} $what]} continue
    set sigs [cov_item_sigs $d]
    set who {}
    if {![llength $sigs]} { set who [list "no signal to follow"] }
    foreach s $sigs {
      foreach w [cov_readers_of $s] {
        if {![regexp $held $w]} { lappend who $w }
      }
    }
    if {[llength $who]} {
      incr kept
      puts "Kept as a hole: $type $what, by [lindex $who 0]"
      continue
    }
    lappend items [list [dict get $d cid] $type $what]
  }
  puts "Kept as holes: $kept items of the receive side"
  set dead [prove_dead $facts $items]
  puts "Proven dead: [llength $dead] of [llength $items] open items"
  # cov_add doesn't check the rules that the reason names, so they are checked
  # here
  cov_named $why
  if {[llength $dead]} { cov_add $dead $why }
}
waive_dead $facts $held "The register port is unconnected. Proven in this run\
  to never happen, with no readers except fdi_lpCfgCrd and fdi_lpCfg, held at 0\
  by assert_fdi_config_no_credit_from_protocol_layer and \
      assert_fdi_config_no_req_without_register_port, and by the check\
  assert_protocol_layer_invalid_packet_not_forwarded"

# Write of a memory has an implicit else branch without a statement
cov_waive Undetectable branch ram_32x128 {implicit else} \
  "An empty branch, the memory holds"

# Protocol and format of the remote always equal the local ones
cov_waive Unreachable toggle \
  {ProtocolLayer(View)?|ProtocolState(Controller|RequestSM)} \
  {negotiated(Protocol|FlitFormat)(Reg)?(_0)?\[} \
  "The tool proves it can't happen, by assume_fdi_link_info_sampled_protocol_is_streaming_raw"

# Inputs that the block does not use
cov_waive_no_reader toggle ProtocolLayer(View)? \
  {"((dut\.)?(io_)?fdi_[rt]xLclk|fdi_plStream_0|dut\.io_fdi_plStream)} \
  "The block doesn't use this input"
cov_waive Undetectable toggle ProtocolLayerView {"fdi_plStream\[\d\]"} \
  "The block doesn't use this input, only assume_fdi_receive_stream_id reads it"

# Status and request signals that neither the parent nor the block reads
cov_waive_no_reader toggle ProtocolStateRequestSM \
  {stateRequest\.io_ctrl_((corr|(nonF|f)atal)ProtoReport|requestLinkError)} \
  "The state request doesn't depend on it, the parent acts on it"
cov_waive_no_reader toggle ReqAckRequester \
  {wakeHandshake\.(io_ctrl_doneHandshake|waitingOnPeer)"} \
  "The parent module doesn't read this flag"
cov_waive_no_reader toggle ReqAckResponder \
  {clkHandshake\.io_ctrl_ungateClocks"} "The parent module doesn't read this flag"
cov_waive_no_reader toggle FdiRxActiveResponder \
  {rxActive\.io_ctrl_receiverActive"} "The parent module doesn't read this flag"
cov_waive Undetectable branch spec_fdi_pkg {code block} \
  "A function of the checker, not of the design"

# Target with the other clock setting proves rules of the same names, so
# each run checks the names in its own target
foreach r \
    {assert_fdi_config_no_credit_from_protocol_layer assert_fdi_config_no_req_without_register_port
    assert_protocol_layer_invalid_packet_not_forwarded} {
  cov_named_in $env(VERIF_TARGET) $r
}
