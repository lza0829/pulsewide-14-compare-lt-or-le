#!/usr/bin/env python3
"""相等临界拍计入口径的互换核验。

独立于页面验收，直接驱动 comp_policy + run_duty 仿真：

1. 分别在 comp_strict / comp_loose 两档下跑相等拍专项，确认各自 TB_PASS；
2. 解析 eq.log 里的口径横幅，要求两档在相等拍归属上互斥相反；
3. 零占空对照由 tb_pwm_eq 内部强制，两档都不得冒出高拍（失败即 TB_FAIL）；
4. 模拟冷启动：重新 import comp_policy 读盘，规则必须仍是最后落盘的那一档；
5. 核验结束恢复开测前的口径，旁路双线程夹具原样不动。
"""

from __future__ import annotations

import importlib
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from harness import comp_policy as cp  # noqa: E402

RUNS = ROOT / "data" / "runs"


def _run_duty() -> str:
    proc = subprocess.run(
        ["sh", str(ROOT / "scripts" / "run_duty.sh")],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        timeout=180,
    )
    if proc.returncode != 0:
        raise AssertionError(
            "run_duty 失败:\n" + (proc.stdout or "") + (proc.stderr or "")
        )
    return (RUNS / "eq.log").read_text(encoding="utf-8", errors="replace")


def _banner(log: str) -> str:
    for line in log.splitlines():
        if line.startswith("TB_PASS eq"):
            return line.strip()
    raise AssertionError("eq.log 缺少 TB_PASS 横幅:\n" + log)


def main() -> int:
    saved = cp.current_rule()
    findings: list[str] = []
    try:
        banners: dict[str, str] = {}
        eq_membership: dict[str, bool] = {}

        for rule in (cp.STRICT, cp.LOOSE):
            cp.write_rule(rule)
            # 冷启动视角：清掉模块缓存重新加载，规则只能从落盘文件恢复
            importlib.reload(cp)
            assert cp.current_rule() == rule, f"冷启动后口径未锚定在 {rule}"
            banner = _banner(_run_duty())
            banners[rule] = banner
            view = cp.rule_view(rule)
            eq_membership[rule] = view["eq_in_high"]
            findings.append(
                f"{rule}（{view['label']}）：相等拍电平={view['eq_tick_level']}，"
                f"高拍集合{view['high_set_contains_eq']} | {banner}"
            )

        # 互斥相反：两档对相等拍是否计入高拍集合必须结论相反
        if eq_membership[cp.STRICT] == eq_membership[cp.LOOSE]:
            raise AssertionError("两档在相等拍归属上未互斥")
        if eq_membership[cp.STRICT] is not False or eq_membership[cp.LOOSE] is not True:
            raise AssertionError("严格档应排除相等拍、宽松档应纳入相等拍")
        if "equality_tick=low_excluded" not in banners[cp.STRICT]:
            raise AssertionError("严格档横幅与口径不一致")
        if "equality_tick=high_in_set" not in banners[cp.LOOSE]:
            raise AssertionError("宽松档横幅与口径不一致")

        # 冷启动再查：落盘文件即最终锚点
        importlib.reload(cp)
        cold = cp.current_rule()
        if cold != cp.LOOSE:
            raise AssertionError(f"冷启动读到 {cold}，预期 comp_loose")
        findings.append(f"冷启动再查占空对照页：口径锚定 {cold}")

        print("EQ_FLIP_PASS 两档互斥且冷启动锚定一致")
        for line in findings:
            print(" -", line)
        return 0
    finally:
        # 恢复开测前口径，保持工作区策略状态不被本脚本带走
        cp.write_rule(saved)
        importlib.reload(cp)


if __name__ == "__main__":
    raise SystemExit(main())
