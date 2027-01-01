// Names of the link training messages, indexed by message code and subcode
package sb_msg_pkg;
  // All codes that have a name below, used for the coverage
  localparam logic [15:0] MESSAGES [] = '{
    16'h0000, 16'h0100, 16'h0101, 16'h0200, 16'h0201, 16'h810C, 16'h8501,
    16'h8502, 16'h8503, 16'h8504, 16'h8505, 16'h8506, 16'h8507, 16'h8508,
    16'h8509, 16'h850A, 16'h850B, 16'h850D, 16'h8A01, 16'h8A02, 16'h8A03,
    16'h8A04, 16'h8A05, 16'h8A06, 16'h8A07, 16'h8A08, 16'h8A09, 16'h8A0A,
    16'h8A0B, 16'h8A0D, 16'h9100, 16'h9501, 16'h9A01, 16'hA500, 16'hA501,
    16'hA502, 16'hA503, 16'hA504, 16'hA505, 16'hA506, 16'hA507, 16'hA508,
    16'hA509, 16'hA50A, 16'hA50B, 16'hA50C, 16'hA50D, 16'hA50E, 16'hA50F,
    16'hA510, 16'hA511, 16'hA512, 16'hA513, 16'hA514, 16'hAA00, 16'hAA01,
    16'hAA02, 16'hAA03, 16'hAA04, 16'hAA05, 16'hAA06, 16'hAA07, 16'hAA08,
    16'hAA09, 16'hAA0A, 16'hAA0B, 16'hAA0C, 16'hAA0D, 16'hAA0E, 16'hAA0F,
    16'hAA10, 16'hAA11, 16'hAA12, 16'hAA13, 16'hAA14, 16'hB500, 16'hB501,
    16'hB502, 16'hB503, 16'hB504, 16'hB505, 16'hB506, 16'hB507, 16'hB508,
    16'hB509, 16'hB50A, 16'hB50B, 16'hB50C, 16'hB50D, 16'hB50E, 16'hB510,
    16'hB511, 16'hB512, 16'hB513, 16'hB514, 16'hB515, 16'hB516, 16'hB517,
    16'hB518, 16'hB519, 16'hB51B, 16'hB51C, 16'hB51D, 16'hB51E, 16'hB51F,
    16'hB521, 16'hB522, 16'hBA00, 16'hBA01, 16'hBA02, 16'hBA03, 16'hBA04,
    16'hBA05, 16'hBA06, 16'hBA07, 16'hBA08, 16'hBA09, 16'hBA0A, 16'hBA0B,
    16'hBA0C, 16'hBA0D, 16'hBA0E, 16'hBA10, 16'hBA11, 16'hBA12, 16'hBA13,
    16'hBA14, 16'hBA15, 16'hBA16, 16'hBA17, 16'hBA18, 16'hBA19, 16'hBA1B,
    16'hBA1C, 16'hBA1D, 16'hBA1E, 16'hBA1F, 16'hBA21, 16'hBA22, 16'hC501,
    16'hCA01, 16'hD500, 16'hD501, 16'hDA00, 16'hDA01, 16'hE500, 16'hEA00,
    16'h0104, 16'h0108, 16'h0109, 16'h010A, 16'h010B, 16'h010C, 16'h0204,
    16'h0208, 16'h0209, 16'h020A, 16'h020B, 16'h020C, 16'h0301, 16'h0304,
    16'h0308, 16'h0309, 16'h030C, 16'h0401, 16'h0404, 16'h0408, 16'h0409,
    16'h040C, 16'h0202, 16'h0402};

  function automatic string sb_msg_name(logic [7:0] code, logic [7:0] sub);
    case ({code, sub})
      16'h0000: return "Nop.Crd";
      16'h0100: return "AdvCap.Adapter";
      16'h0101: return "LinkMgmt.RDI.Req.Active";
      16'h0200: return "FinCap.Adapter";
      16'h0201: return "LinkMgmt.RDI.Rsp.Active";
      16'h810C: return "Rx Init D to C sweep done with results";
      16'h8501: return "Start Tx Init D to C point test req";
      16'h8502: return "LFSR_clear_error req";
      16'h8503: return "Tx Init D to C results req";
      16'h8504: return "End Tx Init D to C point test req";
      16'h8505: return "Start Tx Init D to C eye sweep req";
      16'h8506: return "End Tx Init D to C eye sweep req";
      16'h8507: return "Start Rx Init D to C point test req";
      16'h8508: return "Rx Init D to C Tx Count Done req";
      16'h8509: return "End Rx Init D to C point test req";
      16'h850A: return "Start Rx Init D to C eye sweep req";
      16'h850B: return "Rx Init D to C results req";
      16'h850D: return "End Rx Init D to C eye sweep req";
      16'h8A01: return "Start Tx Init D to C point test resp";
      16'h8A02: return "LFSR_clear_error resp";
      16'h8A03: return "Tx Init D to C results resp";
      16'h8A04: return "End Tx Init D to C point test resp";
      16'h8A05: return "Start Tx Init D to C eye sweep resp";
      16'h8A06: return "End Tx Init D to C eye sweep resp";
      16'h8A07: return "Start Rx Init D to C point test resp";
      16'h8A08: return "Rx Init D to C Tx Count Done resp";
      16'h8A09: return "End Rx Init D to C point test resp";
      16'h8A0A: return "Start Rx Init D to C eye sweep resp";
      16'h8A0B: return "Rx Init D to C results resp";
      16'h8A0D: return "End Rx Init D to C eye sweep resp";
      16'h9100: return "SBINIT out of Reset";
      16'h9501: return "SBINIT done req";
      16'h9A01: return "SBINIT done resp";
      16'hA500: return "MBINIT.PARAM configuration req";
      16'hA501: return "MBINIT.PARAM SBFE req";
      16'hA502: return "MBINIT.CAL Done req";
      16'hA503: return "MBINIT.REPAIRCLK init req";
      16'hA504: return "MBINIT.REPAIRCLK result req";
      16'hA505: return "MBINIT.REPAIRCLK apply repair req";
      16'hA506: return "MBINIT.REPAIRCLK check repair init req";
      16'hA507: return "MBINIT.REPAIRCLK check results req";
      16'hA508: return "MBINIT.REPAIRCLK done req";
      16'hA509: return "MBINIT.REPAIRVAL init req";
      16'hA50A: return "MBINIT.REPAIRVAL result req";
      16'hA50B: return "MBINIT.REPAIRVAL apply repair req";
      16'hA50C: return "MBINIT.REPAIRVAL done req";
      16'hA50D: return "MBINIT.REVERSALMB init req";
      16'hA50E: return "MBINIT.REVERSALMB clear error req";
      16'hA50F: return "MBINIT.REVERSALMB result req";
      16'hA510: return "MBINIT.REVERSALMB done req";
      16'hA511: return "MBINIT.REPAIRMB start req";
      16'hA512: return "MBINIT.REPAIRMB Apply repair req";
      16'hA513: return "MBINIT.REPAIRMB end req";
      16'hA514: return "MBINIT.REPAIRMB apply degrade req";
      16'hAA00: return "MBINIT.PARAM configuration resp";
      16'hAA01: return "MBINIT.PARAM SBFE resp";
      16'hAA02: return "MBINIT.CAL Done resp";
      16'hAA03: return "MBINIT.REPAIRCLK init resp";
      16'hAA04: return "MBINIT.REPAIRCLK result resp";
      16'hAA05: return "MBINIT.REPAIRCLK apply repair resp";
      16'hAA06: return "MBINIT.REPAIRCLK check repair init resp";
      16'hAA07: return "MBINIT.REPAIRCLK check results resp";
      16'hAA08: return "MBINIT.REPAIRCLK done resp";
      16'hAA09: return "MBINIT.REPAIRVAL init resp";
      16'hAA0A: return "MBINIT.REPAIRVAL result resp";
      16'hAA0B: return "MBINIT.REPAIRVAL apply repair resp";
      16'hAA0C: return "MBINIT.REPAIRVAL done resp";
      16'hAA0D: return "MBINIT.REVERSALMB init resp";
      16'hAA0E: return "MBINIT.REVERSALMB clear error resp";
      16'hAA0F: return "MBINIT.REVERSALMB result resp";
      16'hAA10: return "MBINIT.REVERSALMB done resp";
      16'hAA11: return "MBINIT.REPAIRMB start resp";
      16'hAA12: return "MBINIT.REPAIRMB Apply repair resp";
      16'hAA13: return "MBINIT.REPAIRMB end resp";
      16'hAA14: return "MBINIT.REPAIRMB apply degrade resp";
      16'hB500: return "MBTRAIN.VALVREF start req";
      16'hB501: return "MBTRAIN.VALVREF end req";
      16'hB502: return "MBTRAIN.DATAVREF start req";
      16'hB503: return "MBTRAIN.DATAVREF end req";
      16'hB504: return "MBTRAIN.SPEEDIDLE done req";
      16'hB505: return "MBTRAIN.TXSELFCAL Done req";
      16'hB506: return "MBTRAIN.RXCLKCAL start req";
      16'hB507: return "MBTRAIN.RXCLKCAL done req";
      16'hB508: return "MBTRAIN.VALTRAINCENTER start req";
      16'hB509: return "MBTRAIN.VALTRAINCENTER done req";
      16'hB50A: return "MBTRAIN.VALTRAINVREF start req";
      16'hB50B: return "MBTRAIN.VALTRAINVREF done req";
      16'hB50C: return "MBTRAIN.DATATRAINCENTER1 start req";
      16'hB50D: return "MBTRAIN.DATATRAINCENTER1 end req";
      16'hB50E: return "MBTRAIN.DATATRAINVREF start req";
      16'hB510: return "MBTRAIN.DATATRAINVREF end req";
      16'hB511: return "MBTRAIN.RXDESKEW start req";
      16'hB512: return "MBTRAIN.RXDESKEW end req";
      16'hB513: return "MBTRAIN.DATATRAINCENTER2 start req";
      16'hB514: return "MBTRAIN.DATATRAINCENTER2 end req";
      16'hB515: return "MBTRAIN.LINKSPEED start req";
      16'hB516: return "MBTRAIN.LINKSPEED error req";
      16'hB517: return "MBTRAIN.LINKSPEED exit to repair req";
      16'hB518: return "MBTRAIN.LINKSPEED exit to speed degrade req";
      16'hB519: return "MBTRAIN.LINKSPEED done req";
      16'hB51B: return "MBTRAIN.REPAIR init req";
      16'hB51C: return "MBTRAIN.REPAIR Apply repair req";
      16'hB51D: return "MBTRAIN.REPAIR end req";
      16'hB51E: return "MBTRAIN.REPAIR Apply degrade req";
      16'hB51F: return "MBTRAIN.LINKSPEED exit to phy retrain req";
      16'hB521: return "MBTRAIN.RXCLKCAL TCKN_L shift req";
      16'hB522: return "RECAL.track tx adjust req";
      16'hBA00: return "MBTRAIN.VALVREF start resp";
      16'hBA01: return "MBTRAIN.VALVREF end resp";
      16'hBA02: return "MBTRAIN.DATAVREF start resp";
      16'hBA03: return "MBTRAIN.DATAVREF end resp";
      16'hBA04: return "MBTRAIN.SPEEDIDLE done resp";
      16'hBA05: return "MBTRAIN.TXSELFCAL Done resp";
      16'hBA06: return "MBTRAIN.RXCLKCAL start resp";
      16'hBA07: return "MBTRAIN.RXCLKCAL done resp";
      16'hBA08: return "MBTRAIN.VALTRAINCENTER start resp";
      16'hBA09: return "MBTRAIN.VALTRAINCENTER done resp";
      16'hBA0A: return "MBTRAIN.VALTRAINVREF start resp";
      16'hBA0B: return "MBTRAIN.VALTRAINVREF done resp";
      16'hBA0C: return "MBTRAIN.DATATRAINCENTER1 start resp";
      16'hBA0D: return "MBTRAIN.DATATRAINCENTER1 end resp";
      16'hBA0E: return "MBTRAIN.DATATRAINVREF start resp";
      16'hBA10: return "MBTRAIN.DATATRAINVREF end resp";
      16'hBA11: return "MBTRAIN.RXDESKEW start resp";
      16'hBA12: return "MBTRAIN.RXDESKEW end resp";
      16'hBA13: return "MBTRAIN.DATATRAINCENTER2 start resp";
      16'hBA14: return "MBTRAIN.DATATRAINCENTER2 end resp";
      16'hBA15: return "MBTRAIN.LINKSPEED start resp";
      16'hBA16: return "MBTRAIN.LINKSPEED error resp";
      16'hBA17: return "MBTRAIN.LINKSPEED exit to repair resp";
      16'hBA18: return "MBTRAIN.LINKSPEED exit to speed degrade resp";
      16'hBA19: return "MBTRAIN.LINKSPEED done resp";
      16'hBA1B: return "MBTRAIN.REPAIR init resp";
      16'hBA1C: return "MBTRAIN.REPAIR Apply repair resp";
      16'hBA1D: return "MBTRAIN.REPAIR end resp";
      16'hBA1E: return "MBTRAIN.REPAIR Apply degrade resp";
      16'hBA1F: return "MBTRAIN.LINKSPEED exit to phy retrain resp";
      16'hBA21: return "MBTRAIN.RXCLKCAL TCKN_L shift resp";
      16'hBA22: return "RECAL.track tx adjust resp";
      16'hC501: return "PHYRETRAIN.retrain start req";
      16'hCA01: return "PHYRETRAIN.retrain start resp";
      16'hD500: return "RECAL.track pattern init req";
      16'hD501: return "RECAL.track pattern done req";
      16'hDA00: return "RECAL.track pattern init resp";
      16'hDA01: return "RECAL.track pattern done resp";
      16'hE500: return "TRAINERROR Entry req";
      16'hEA00: return "TRAINERROR Entry resp";
      16'h0104: return "LinkMgmt.RDI.Req.L1";
      16'h0108: return "LinkMgmt.RDI.Req.L2";
      16'h0109: return "LinkMgmt.RDI.Req.LinkReset";
      16'h010A: return "LinkMgmt.RDI.Req.LinkError";
      16'h010B: return "LinkMgmt.RDI.Req.Retrain";
      16'h010C: return "LinkMgmt.RDI.Req.Disable";
      16'h0204: return "LinkMgmt.RDI.Rsp.L1";
      16'h0208: return "LinkMgmt.RDI.Rsp.L2";
      16'h0209: return "LinkMgmt.RDI.Rsp.LinkReset";
      16'h020A: return "LinkMgmt.RDI.Rsp.LinkError";
      16'h020B: return "LinkMgmt.RDI.Rsp.Retrain";
      16'h020C: return "LinkMgmt.RDI.Rsp.Disable";
      16'h0301: return "LinkMgmt.Adapter0.Req.Active";
      16'h0304: return "LinkMgmt.Adapter0.Req.L1";
      16'h0308: return "LinkMgmt.Adapter0.Req.L2";
      16'h0309: return "LinkMgmt.Adapter0.Req.LinkReset";
      16'h030C: return "LinkMgmt.Adapter0.Req.Disable";
      16'h0401: return "LinkMgmt.Adapter0.Rsp.Active";
      16'h0404: return "LinkMgmt.Adapter0.Rsp.L1";
      16'h0408: return "LinkMgmt.Adapter0.Rsp.L2";
      16'h0409: return "LinkMgmt.Adapter0.Rsp.LinkReset";
      16'h040C: return "LinkMgmt.Adapter0.Rsp.Disable";
      16'h0202: return "LinkMgmt.RDI.Rsp.PMNAK";
      16'h0402: return "LinkMgmt.Adapter0.Rsp.PMNAK";
      default: return $sformatf("message %h.%h", code, sub);
    endcase
  endfunction
endpackage
