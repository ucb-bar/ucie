# Deep covers need most of the time, so cap each pass
set_prove_time_limit 10m
prove -all
# After a test in which the remote die had disabled Lanes, both sides repair and
# train again, so the end is some hundred cycles deep. Its trace is found in
# pieces, each from the end of the previous one, and starts at reset.
set deep [get_property_list -include \
  {type cover name *cover_mbtrain_training_completes_after_lanes_off}]
if {[get_status $deep] ne "covered"} {
  set last {}
  set ways {
    h_off_speed {u_fv.lane_maps_differ && u_fv.in_linkspeed && \
      u_fv.linkspeed_test_started}
    h_off_passed u_fv.passed_with_lanes_off
  }
  foreach s {REPAIR TXSELFCAL RXCLKCAL VALTRAINCENTER VALTRAINVREF
             DATATRAINCENTER1 DATATRAINVREF RXDESKEW DATATRAINCENTER2} {
    lappend ways h_off_$s "u_fv.passed_with_lanes_off && u_fv.state == u_fv.$s"
  }
  lappend ways h_off_again {u_fv.passed_with_lanes_off && \
    u_fv.in_linkspeed && u_fv.linkspeed_test_started}
  foreach {step point} {
    tested {u_fv.linkspeed_test_done_q && u_fv.responder_test_done && \
      !u_fv.linkspeed_has_errors}
    asked {u_fv.linkspeed_req_sent_q[3] && !u_fv.linkspeed_req_sent_q[0] && \
      !u_fv.linkspeed_req_received_q[0]}
    agreed {u_fv.linkspeed_resp_received_q[3] && \
      u_fv.linkspeed_resp_sent_q[3] && !u_fv.linkspeed_req_sent_q[0] && \
      !u_fv.linkspeed_req_received_q[0]}
  } {
    lappend ways h_off_$step "u_fv.passed_with_lanes_off && \
      u_fv.in_linkspeed && $point"
  }
  foreach {way point} $ways {
    cover -name $way "@(posedge clk) disable iff (rst) $point"
    set from [expr {$last eq {} ? {} : [list -from $last]}]
    # On a busy machine a piece may need more than the first limit
    foreach limit {10m 40m} {
      prove -property <embedded>::$way {*}$from -time_limit $limit
      if {[get_status <embedded>::$way] eq "covered"} break
    }
    set last <embedded>::$way
    if {[get_status $last] ne "covered"} break
  }
  if {[get_status $last] eq "covered"} {
    prove -property $deep -from $last -time_limit 15m
  }
}
# On a busy machine the pass above can end before every proof has finished, so
# the open properties get a separate pass
set open {}
foreach p [get_property_list -include {type {assert cover}}] {
  if {[get_status $p] ni {proven covered unreachable cex}} { lappend open $p }
}
if {[llength $open]} {
  prove -property $open -with_proven -time_limit 90m
}
