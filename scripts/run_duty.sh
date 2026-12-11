#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
RTL="rtl/period_counter.v rtl/duty_compare.v rtl/deadtime_insert.v rtl/edge_stamp.v rtl/mid_reload.v rtl/dual_channel.v rtl/fault_sticky.v rtl/batch_pack.v rtl/pwm_shaper.v rtl/pwm_top.v"
# 相等临界拍计入口径从持久化策略读取（comp_strict 无宏 / comp_loose 给 -D DUTY_EQ_HIGH）
COMP_MACRO="$(python3 -c 'from harness import comp_policy as c; print(" ".join(c.macro_flags()))')"
# shellcheck disable=SC2086
iverilog -g2012 -I rtl $COMP_MACRO -o "$OUT/duty.vvp" $RTL tb/tb_pwm_duty.v
vvp "$OUT/duty.vvp" | tee "$OUT/duty.log"
grep -q "TB_PASS" "$OUT/duty.log"
# 相等临界拍专项：四档样本 + 零占空对照，结论必须与当前口径锚定
# shellcheck disable=SC2086
iverilog -g2012 -I rtl $COMP_MACRO -o "$OUT/eq.vvp" $RTL tb/tb_pwm_eq.v
vvp "$OUT/eq.vvp" | tee "$OUT/eq.log"
grep -q "TB_PASS" "$OUT/eq.log"
python3 - <<'PY'
from harness import comp_policy as c
view = c.rule_view()
print(f"EQ_RULE {view['rule']} equality_tick={view['eq_tick_level']} high_set={view['high_set_contains_eq']}")
PY
