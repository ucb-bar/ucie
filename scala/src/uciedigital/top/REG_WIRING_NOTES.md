# UcieDigitalTop register wiring notes

Context: `UcieDigitalTop.scala:100-144` currently ties every register-facing
control/status signal to `DontCare`/0 (see the `TODO: pending connection`
comment). This doc maps out, field by field, what exists today and what each
one should connect to in order to bring `mainbandSel = ucie` up for real.

Legend for **Status** column: ✅ data exists, just needs routing · ⚠️ partial
(needs new logic, e.g. edge-detect) · ❌ no producer exists in HW today.

## 1. `RegsToLink` → drives training (from `UcieLinkDvsecRegs`, DVSEC Link Control)

| Field | Meaning | Proposed sink | Status |
|---|---|---|---|
| `startTraining` | pulses on `start_link_training` write | `logicalPhy.io.ctrl.swStartLinkTraining` | ✅ direct — `LogicalPhy.scala:101` consumes this exact signal |
| `retrain` | pulses on `retrain_link` write | `protocolLayer.io.ctrl.requestRetrain` | ✅ direct, but confirm `LinkTrainingSM` also needs a nudge to re-enter MBTRAIN, not just the FDI-level state controller |
| `targetWidth` | desired link width encoding | no current sink | ❌ nothing in `LogicalPhyCtrlIO`/`LinkOperationParameters` takes a target-width select today |
| `targetSpeed` | desired link speed encoding | no current sink | ❌ same — `PHYParamExchangeIO.maxDataRate` is what gets *negotiated*, not a software target input |
| `rawFormatEnable` | enable raw flit format | maybe `d2dAdapter` (`FDIProtocol`/`FDIFlitFormat` are hardcoded to `streamingNoManagementTransport`/`rawFormat` at `D2DAdapter.scala:47-48`) | ❌ currently hardcoded, not register-driven |
| `corrProtoReport`/`nonFatalProtoReport`/`fatalProtoReport` | enable protocol-layer error reporting | no sink identified yet | ❌ |

## 2. `LinkToRegs` ← reports status (DVSEC Link Status)

| Field | Proposed source | Status |
|---|---|---|
| `linkUp` | `logicalPhy.io.status.ltState === LTState.sACTIVE` | ✅ |
| `linkTraining` | `logicalPhy.io.status.ltState =/= sRESET && =/= sACTIVE` | ✅ |
| `trainingDone` | edge-detect: `ltState` transitions into `sACTIVE` | ⚠️ needs a `RegNext`-based edge detector — register block gates auto-clear on a pulse (`RegFieldTypes.RWautoClear`), a level will misbehave |
| `retrainDone` | edge-detect: `sPHYRETRAIN`/similar → `sACTIVE` | ⚠️ same as above, and need to disambiguate "retrain" vs "first training" done |
| `flitFormat`/`rawFormatEnabled` | `protocolLayer.io.status.negotiatedFlitFormat` | ✅ |
| `linkWidthEnabled`/`linkSpeedEnabled` | `logicalPhy.io.status.negotiatedPhyParamSettings.bits` (`maxDataRate`, `ucieSx8`) | ⚠️ needs the same decode `LogicalPhy.scala:461-469` already does for `io.rdi.plLnkCfg` — reuse rather than re-derive |
| `x32AdvPkgEnabled` | no source identified | ❌ |
| `statusChanged`/`bwChanged` | derived (edge-detect on the above changing) | ⚠️ needs new logic, not a passthrough |
| `corrErr`/`uncorrNonFatal`/`uncorrFatal` | intended source is `AdapterToRegs.uncorrErrSet`/`corrErrSet`, not `LinkToRegs` directly — but see §3, that data doesn't exist | ❌ |

**Aside — `UcieRegBlockIO.linkReset`:** this is a separate signal from anything
above, and its direction is the opposite of what it looks like. It's an
`Input` *into* the register block ([UcieRegBlockIO.scala](../regs/UcieRegBlock.scala#L8)),
used only to pick the register block's own reset domain (`RegFieldTypes.UcieResets`:
`nonSticky = sticky || linkReset`, clearing volatile/RW1C status bits when the
link resets). It is **not** a request line like `RegsToLink`/`protocolLayer.io.ctrl`
— it should be *driven from* a real link-reset event (e.g. `protocolLayer.io.status.linkState === FDIState.linkReset`),
not read to derive one. Currently hardcoded `false.B` in `UcieDigitalTop.scala:110/130`.

## 3. `AdapterToRegs` / `RegsToAdapter` — D2D Adapter (biggest gap)

`D2DAdapterIO` ([D2DAdapter.scala:10-13](../d2dadapter/D2DAdapter.scala#L10-L13)) exposes **only `fdi`/`rdi`** — no `ctrl`/`status` port exists to hang these on.

| Field | Proposed source/sink | Status |
|---|---|---|
| `uncorrErrSet` (Vec 6) | no producer anywhere in `d2dadapter/` | ❌ needs new error-detection logic added to `D2DAdapter`/`AdapterSM` |
| `corrErrSet` (Vec 5) | same | ❌ |
| `headerLog1` | candidate: capture the `ADVCAP_ADAPTER` sideband payload in `D2DSidebandModule` — today it only surfaces as an opcode (`io.sb.rcv := SideBandMessage.ADV_CAP`, [D2DSidebandModule.scala:111-113](../d2dadapter/D2DSidebandModule.scala#L111-L113)), payload bits are dropped | ❌ needs new capture register + a new IO port out of `D2DSidebandModule` → `D2DAdapter` → top |
| `headerLog2` (timeout/overflow/lsmResponse/lsmId/paramExchSuccess/flitFormat) | no producer | ❌ |
| `advCapAdapter`/`finCapAdapter` | outgoing side sends a **hardcoded constant** (`D2DSidebandConstant.ADV_CAP_MESSAGE_DATA`, line 9) instead of deriving it from local capability regs; incoming payload isn't captured either | ❌ both directions need new logic |
| `RegsToAdapter.uncorrMask/uncorrSeverity/corrMask/remoteRegAccessThreshold` | no consumer — there's no error logic to mask/gate | ❌ |

**Bottom line:** unlike §1/§2 (data exists, just needs routing + minor edge-detect
logic), §3 requires writing new RTL in `D2DAdapter`/`AdapterSM`/`D2DSidebandModule`
before there's anything to wire at all.

## 4. `protocolLayer.io.ctrl` / `.status`

See `ProtocolLayerCtrlIO`/`ProtocolLayerStatusIO` ([ProtocolTypes.scala:21-34](../protocol/ProtocolTypes.scala#L21-L34)).

| Field | Direction | Notes |
|---|---|---|
| `ctrl.requestRetrain` | in | ← `RegsToLink.retrain` (see §1) |
| `ctrl.requestLinkReset` | in | no DVSEC source — `UcieLinkDvsecRegs` has no "reset link" control field |
| `ctrl.requestDisable` | in | no DVSEC source — `UcieLinkDvsecRegs` has no "disable link" field |
| `status.linkState` | out | → `LinkToRegs.linkUp` (via `=== FDIState.active`) |
| `status.negotiatedProtocolValid`/`negotiatedProtocol` | out | no register sink identified |
| `status.negotiatedFlitFormat` | out | → `LinkToRegs.flitFormat`/`rawFormatEnabled` |
| `status.stalled` | out | no register sink identified |
| `status.rxOverflow` | out | candidate for `AdapterToRegs.uncorrErrSet`/`corrErrSet` once that plumbing exists (§3) |

## 5. `logicalPhy.io.ctrl` / `.status`

See `LogicalPhyCtrlIO`/`LogicalPhyStatusIO` ([LogicalPhy.scala:27-45](../logphy/LogicalPhy.scala#L27-L45)).

| Field | Direction | Notes |
|---|---|---|
| `ctrl.pwrGood` | in | explicitly marked `// TODO: DVSEC, custom` at [LinkTrainingSM.scala:20](../logphy/modules/linktraining/LinkTrainingSM.scala#L20) — confirms this is a known, intended register hookup, not yet a DVSEC field. Gates the `sRESET → sSBINIT` transition together with `pllLock` ([LinkTrainingSM.scala:1141](../logphy/modules/linktraining/LinkTrainingSM.scala#L1141)) |
| `ctrl.retryTrainingAmt` | in | constant from `UcieRegParams`/new register, or hardcode a default |
| `ctrl.localPhyParamSettings` | in | this side's advertised PHY params (voltageSwing/maxDataRate/...) — derive from `UcieRegParams.phyCapability` or a new register |
| `ctrl.linkTrainingParameters` | in | training pattern-generator config — likely fine as fixed defaults, not software-controlled |
| `ctrl.swStartLinkTraining` | in | ← `RegsToLink.startTraining` (see §1) |
| `ctrl.maxErrorThresholdPerLane` | in | constant or new register |
| `ctrl.changeInRuntimeLinkCtrlRegsDetected` / `runtimeLinkCtrlBusyBit` | in | runtime-register-access flow — no DVSEC field currently models this |
| `ctrl.runtimeRequestForRepair` | in | no source identified |
| `status.ltState`/`currentState` | out | → `LinkToRegs.linkUp`/`linkTraining`/`trainingDone`/`retrainDone` (§2) |
| `status.trainingTimedout` | out | candidate for `LinkToRegs.uncorrFatal` or a dedicated error bit |
| `status.negotiatedPhyParamSettings` | out | → `LinkToRegs.linkWidthEnabled`/`linkSpeedEnabled` |
| `status.sideband.*` (sticky *Seen bits + first-fault opcode/header) | out | candidate for `AdapterToRegs.headerLog1`/`headerLog2`, but note `headerLog1` already has another producer — the DVSEC mailbox (`UcieRegBlock.scala:36-40`) — so two sources would need arbitrating |

Cross-reference: `pllLock` (used by `ctrl.pwrGood`'s gating condition above) comes
from `phyControlTranslator.io.toDigital.pllLock`, which passes through
`io.analog.status` (`PhyStatusFromPhyIO`, [LogicalPhy.scala:286](../logphy/LogicalPhy.scala#L286)).
That's `logicalPhy.io.analog.status`, tied to `DontCare` at
[UcieDigitalTop.scala:104](UcieDigitalTop.scala#L104). So wiring `pwrGood` alone
isn't sufficient — the analog PHY status path needs to be real too, or the
LTSM never leaves `sRESET`.

`x32AdvPkgEnabled` — confirmed ❌ with no partial credit: there is no `x32`/advanced-package
concept anywhere in `logphy/` or `d2dadapter/` (`PHYParamExchangeIO` only has
`ucieSx8`, no x32 equivalent). This implementation only models Standard
package operation, consistent with the comment in `LogicalPhy.scala:66`
("Current integration target is Standard Package operation in Streaming RAW
mode only").

## 6. `PhyToRegs` / `RegsToPhy` — Logical PHY register block (`D2DPhyRegisterBlock`)

Distinct from the `UcieTLRegs` TXCTL/RXCTL analog knobs already used by
`mainbandSel=tl` — this is the UCIe-spec-defined logical-PHY status/control
register set. See `PhyToRegs`/`RegsToPhy` ([PhyRegBundles.scala:27-57](../regs/PhyRegBundles.scala#L27-L57)).

| Field | Proposed source/sink | Status |
|---|---|---|
| `phyStatus.laneReversal` | `LinkTrainingSM.io.doLaneReversal` (driven by `MBInitSM.io.applyLaneReversal`, [LinkTrainingSM.scala:823-832](../logphy/modules/linktraining/LinkTrainingSM.scala#L823-L832)) | ⚠️ real signal exists, but it's internal to `LinkTrainingSM` and not exposed on `LogicalPhy.io.status` at all — needs a new status field threaded up through `LogicalPhy` first |
| `errorLog.widthDegrade` | `widthDegradeFromAllTo{Lower,Upper}{,By8}` logic in `MBInitSM`/`MBTrainSM` (e.g. [MBTrainSM.scala:359-417](../logphy/modules/linktraining/MBTrainSM.scala#L359-L417)) | ⚠️ same — real logic exists several levels deep, nothing surfaced at `LogicalPhy.io` |
| `errorLog.stateN/stateNm1/stateNm2/stateNm3` | candidate: history of `ltsm.io.currentState`/`ltState` | ⚠️ would need a new shift-register tracking state history, doesn't exist |
| `errLog1Set`, `currentLaneMap`, `linkTestBusy` | no producer found | ❌ |
| `phyControl.rxTerminationControl`/`txEqEnable`/`rxClockModeSelect`/`rxClockPhaseSelect`/`forceX8Width`/`forceIqEnable`/`forceIqParam`/`forceTxEqPresetSetting`/`tarrEnable` | no matching signal anywhere — checked `PhyControlSignalTranslator` (`io.toPhy`/`io.fromPhy`, [PhyControlSignalTranslator.scala:63-88](../logphy/modules/PhyControlSignalTranslator.scala#L63-L88)) and the `phy/macros/` package | ❌ these look like real analog PHY controls (termination, TX equalization, IQ correction) that simply don't exist in this digital-side codebase yet |
| `ts1`/`ts2`/`ts3`/`ts4`, `applyLaneRepair`, `laneRepairId`, `linkTestStart` | no producer/consumer found | ❌ |

**Bottom line:** similar shape to §3 — a few real signals exist (lane
reversal, width degrade) but are buried inside `LinkTrainingSM`'s internals
with no IO path out; most fields (anything analog-control-shaped) have no
backing logic anywhere in the digital repo.

## 7. `MailboxToSideband` — sideband remote-register-access mailbox

`SidebandMailbox` ([SidebandMailbox.scala](../regs/SidebandMailbox.scala)) fully
implements the *register* side (opcode/addr/data regs, a 3-state trigger FSM,
`RW1C` status, `headerLog1` capture) and drives `sb.req`/consumes `sb.resp`
correctly. But nothing on the other end exists: `grep`ing the whole
`uciedigital/` tree for `MailboxSbReq`/`MailboxToSideband` turns up only
`UcieDigitalTop.scala` (where it's tied off, [lines 114-116/134-136](UcieDigitalTop.scala#L114-L136)):
```scala
r.module.io.mailboxSideband.req.ready := true.B      // silently accepts and drops every request
r.module.io.mailboxSideband.resp.valid := false.B    // never responds
```
There is no mailbox-target module anywhere in `sideband/`, `logphy/`, or
`d2dadapter/` that would take a `MailboxSbReq` (opcode/addr/wdata), actually
perform a sideband register access to the remote die's register space, and
produce a `MailboxSbResp`. **Status: ❌, needs a new module** — this is a
third case (alongside §3 and parts of §6) where the register side is fully
built but has no hardware counterpart at all.

## Summary / suggested order of attack

1. **§1/§2 (Link Control/Status)** — cheapest win. Mostly routing plus two
   small edge-detectors (`trainingDone`/`retrainDone`). Gets `start_link_training`
   actually meaningful.
2. **`logicalPhy.io.analog.status`/`.ctrl`** (not detailed above, but referenced
   in §5's `pllLock` cross-reference) — currently `DontCare`/dead, and §1/§2
   depend on it transitively (`pwrGood`+`pllLock` gate `sRESET` exit). Likely
   has to happen before §1/§2 fully work end-to-end, not after.
3. **§3 (D2D Adapter regs)** and **§7 (mailbox)** — need new RTL, no shortcuts.
   Lower priority unless error reporting / remote register access is a
   near-term goal.
4. **§6 (Logical PHY analog regs)** — mixed bag; lane-reversal/width-degrade
   status is cheap once exposed through `LogicalPhy.io`, but the analog
   control fields (termination/TX-eq/IQ) need PHY macro support that doesn't
   exist yet — lowest priority.
