"""相等临界拍计入口径的单一事实源。

两路口径在「计数 == 占空」那一拍上互斥：

- ``comp_strict`` 严格小于才高：相等拍高侧为低，高拍集合不含相等拍；
- ``comp_loose`` 等于仍算高：相等拍高侧维持高，高拍集合纳入相等拍。

口径落盘在 ``policies/active_comp.txt``，冷启动后重新读到的仍是同一规则；
双路旁听夹具（slot_a_line / slot_b_line）不经过本模块，旁路高拍集合不受影响。
"""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
POLICY_DIR = ROOT / "policies"
STATE_FILE = POLICY_DIR / "active_comp.txt"

STRICT = "comp_strict"
LOOSE = "comp_loose"
_CHOICES = (STRICT, LOOSE)

# 口径 -> (iverilog 宏参数, 中文判语, 相等拍是否计入高拍)
_RULE_TABLE = {
    STRICT: {"macro": None, "label": "严格小于才高", "eq_in_high": False},
    LOOSE: {"macro": "DUTY_EQ_HIGH", "label": "等于仍算高", "eq_in_high": True},
}


def normalize(rule: str) -> str:
    """把任意输入收敛到两档合法口径，非法值回落到严格档。"""
    token = (rule or "").strip().lower()
    if token in _CHOICES:
        return token
    # 兼容白话别名
    if token in ("loose", "le", "include_eq", "eq_high", "等于仍算高"):
        return LOOSE
    if token in ("strict", "lt", "exclude_eq", "严格小于才高"):
        return STRICT
    return STRICT


def current_rule() -> str:
    """读取当前口径；落盘缺失或被弄脏时回落到严格档并写回。"""
    try:
        token = STATE_FILE.read_text(encoding="utf-8").strip()
    except OSError:
        token = ""
    rule = normalize(token)
    if token != rule:
        write_rule(rule)
    return rule


def write_rule(rule: str) -> str:
    """翻转/设定口径并持久化，返回落盘后的合法口径。"""
    rule = normalize(rule)
    POLICY_DIR.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(rule + "\n", encoding="utf-8")
    return rule


def flip_rule() -> str:
    """调换到对门口径并落盘。"""
    return write_rule(LOOSE if current_rule() == STRICT else STRICT)


def macro_flags(rule: str | None = None) -> list[str]:
    """供 iverilog/yosys 使用的编译宏参数；严格档不需要任何宏。"""
    rule = normalize(rule) if rule is not None else current_rule()
    macro = _RULE_TABLE[rule]["macro"]
    return ["-D", macro] if macro else []


def rule_view(rule: str | None = None) -> dict:
    """给观测页/控制面的口径摘要。"""
    rule = normalize(rule) if rule is not None else current_rule()
    info = _RULE_TABLE[rule]
    return {
        "rule": rule,
        "label": info["label"],
        "eq_in_high": info["eq_in_high"],
        "eq_tick_level": "高" if info["eq_in_high"] else "低",
        "high_set_contains_eq": "纳入相等拍" if info["eq_in_high"] else "不含相等拍",
    }


def expected_high(count: int, duty: int, rule: str | None = None) -> bool:
    """参考模型：与 rtl/duty_compare.v 同口径的纯软件判据，供对拍。"""
    rule = normalize(rule) if rule is not None else current_rule()
    if duty == 0:
        return False
    return count <= duty if rule == LOOSE else count < duty
