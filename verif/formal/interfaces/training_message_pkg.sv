// MsgInfo of the messages between two Physical Layers in training, as the
// spec's tables list it

package training_message_pkg;

  import sideband_packet_pkg::*;

  // Requests and responses of training have codes from 80h on. FFh is a vendor
  // defined message.
  function automatic logic is_training(packet_t p);
    return is_message(opcode(p)) && msgcode(p) inside {[8'h80:8'hef]};
  endfunction

  // Whether MsgInfo is a value that the spec defines, ignoring reserved bits. A
  // message that is not listed here has 0000h.
  function automatic logic info_defined(packet_t p);
    logic [15:0] info;
    info = msginfo(p);
    if (!is_training(p)) return 1'b1;
    if (has_data(opcode(p))) begin
      case ({msgcode(p), msgsubcode(p)})
        // The start requests of the four tests carry an error threshold
        16'h8501, 16'h8505, 16'h8507, 16'h850a: return 1'b1;

        // Results of a test and of REVERSALMB
        16'h8a03, 16'h8a0b, 16'haa0f: return 1'b1;

        // Sideband features response
        16'haa01: return info inside {INFO_REGULAR, INFO_STALL};
        default: return info == '0;
      endcase
    end
    case ({msgcode(p), msgsubcode(p)})
      // Result of SBINIT, of the clock, its check and Valid
      16'h9100, 16'haa04, 16'haa07, 16'haa0a: return 1'b1;

      // Which clock or Valid Lane to repair
      16'ha505: return info[3:0] inside {4'h0, 4'h1, 4'h2};
      16'ha50b: return info[1:0] == 2'h0;

      // Lane map. Its allowed values depend on the package, so MBINIT and
      // MBTRAIN judge it.
      16'ha514, 16'hb51e: return 1'b1;

      // LINKSPEED done response
      16'hba19: return info inside {INFO_REGULAR, INFO_STALL};

      // Shift of TCKN, and whether it was done
      16'hb521, 16'hba21: return 1'b1;

      // Retrain encoding
      16'hc501, 16'hca01: return info[2:0] inside {3'b001, 3'b010, 3'b100};

      // Runtime recalibration, the adjustment and its status
      16'hb522: return 1'b1;
      16'hba22: return info[1:0] != 2'b00;
      default: return info == '0;
    endcase
  endfunction

  // Messages for Advanced Package, for rates above 32 GT/s and for features
  // that this design never agrees on. No module here takes them.
  function automatic logic is_never_ours(packet_t p);
    return is_training(p) &&
      {msgcode(p), msgsubcode(p)} inside
        {16'ha505, 16'ha50b, 16'haa01, 16'hb521, 16'hba21};
  endfunction

  // This request takes the Link down, as an error does
  function automatic logic is_trainerror_req(packet_t p);
    return is_msg(p, 8'he5, 8'h00);
  endfunction

endpackage
