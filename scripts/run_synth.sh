#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
RTL="rtl/period_counter.v rtl/duty_compare.v rtl/deadtime_insert.v rtl/edge_stamp.v rtl/mid_reload.v rtl/dual_channel.v rtl/fault_sticky.v rtl/batch_pack.v rtl/pwm_shaper.v rtl/pwm_top.v"
# 综合也必须按同一口径给宏，保证晒单与波形裁决一致
COMP_DEFINE="$(python3 -c 'from harness import comp_policy as c; v=c.rule_view(); print("-D DUTY_EQ_HIGH" if v["eq_in_high"] else "")')"
# shellcheck disable=SC2086
yosys -Q -p "
  read_verilog -I rtl $COMP_DEFINE $RTL
  hierarchy -check -top pwm_top
  proc; opt; fsm; opt; memory; opt
  check -assert
  stat
" 2>&1 | tee "$OUT/synth.log"
if grep -E '\$_DLATCH|\$dlatch' "$OUT/synth.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL latch_markers_present" | tee -a "$OUT/synth.log"
  exit 1
fi
if grep -Ei "inferred latch|latches were inferred" "$OUT/synth.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL inferred_latch_wording" | tee -a "$OUT/synth.log"
  exit 1
fi
echo "SYNTH_PASS no_latch_markers" | tee -a "$OUT/synth.log"
