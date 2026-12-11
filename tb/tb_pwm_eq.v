`timescale 1ns/1ps
// 相等临界拍专项：四档样本 + 零占空对照
//
// 同一套激励在两种编译口径下互斥：
//   严格档（无 DUTY_EQ_HIGH）：count==duty 拍高侧为低，高拍集合不含相等拍；
//   宽松档（定义 DUTY_EQ_HIGH）：count==duty 拍高侧维持高，高拍集合纳入相等拍。
// 零占空对照在任一口径下都不得出现任何高拍。
//
// 采样时序（与既有 tb_pwm_basic 的 posedge 沿采约定一致）：
//   count/raw_high 在 posedge 后 #1 采——count 已更新为本拍值，
//   duty_compare 是纯组合逻辑，raw_high 立即按本拍 count 裁决，两者同拍对齐；
//   外脚 pwm_p 经 deadtime_insert 寄存，沿前电平对应两拍前的 count，故外脚核的是
//   「两拍前 count 的期望电平」，采样窗口先空两拍建立流水线基线。
module tb_pwm_eq;
    reg clk = 0;
    reg rst_n = 0;
    reg enable = 0;
    reg load_pulse = 0;
    reg [7:0] period_cfg = 8'd16;
    reg [7:0] duty_cfg   = 8'd4;
    reg [3:0] dead_cfg   = 4'd0;
    always #5 clk = ~clk;

    wire pwm_p, pwm_n, wrap_out, sticky, a_seen, b_seen, batch_reject;
    wire [7:0] count_out, rise_count;
    wire [3:0] accepted_id;
    // 比较钩直出信号：未经死区整形的高侧电平，相等拍归属在这里裁决
    wire raw_high = dut.raw_high;

    pwm_top dut (
        .clk(clk), .rst_n(rst_n), .enable(enable),
        .load_pulse(load_pulse), .period_cfg(period_cfg), .duty_cfg(duty_cfg),
        .dead_cfg(dead_cfg),
        .fault_pulse(1'b0), .clear_fault(1'b0),
        .pwm_p(pwm_p), .pwm_n(pwm_n), .count_out(count_out), .wrap_out(wrap_out),
        .rise_count(rise_count), .sticky(sticky), .a_seen(a_seen), .b_seen(b_seen),
        .accepted_id(accepted_id), .batch_reject(batch_reject)
    );

    integer failures = 0;

    // 参考判据：必须与 rtl/duty_compare.v 同一口径
    function ref_high;
        input [7:0] c;
        input [7:0] d;
        begin
            if (d == 8'd0)
                ref_high = 1'b0;
`ifdef DUTY_EQ_HIGH
            else ref_high = (c <= d);
`else
            else ref_high = (c < d);
`endif
        end
    endfunction

    // 重新装册并越过当前半圈，等回绕后从整圈开头采样
    task reload;
        input [7:0] per;
        input [7:0] dty;
        input [3:0] ded;
        begin
            period_cfg = per;
            duty_cfg   = dty;
            dead_cfg   = ded;
            @(posedge clk);
            load_pulse = 1;
            @(posedge clk);
            load_pulse = 0;
            enable     = 1;
            @(posedge wrap_out);
            @(posedge clk);
        end
    endtask

    // 逐拍采集两整圈：
    //   1) 比较钩 raw_high 与本拍 count 参考判据逐拍对拍；
    //   2) 单独裁决 count==duty 相等拍的电平与高拍集合归属；
    //   3) 外脚 pwm_p 必须等于「两拍前 count」的期望电平（deadtime_insert 一级
    //      寄存，且其沿前输入对应当前 count 的前一拍裁决）；
    //   4) 带死区时确认 pwm_p/pwm_n 同低窗口确实出现。
    task collect;
        input [127:0] tag;
        input [7:0]   per;
        input [7:0]   dty;
        input [3:0]   ded;
        integer       tick;
        integer       cyc;
        integer       eq_seen;
        integer       eq_in_set;
        integer       eq_level_bad;
        integer       raw_bad;
        integer       pin_bad;
        integer       both_low_gap;
        reg [7:0]     cur_count;
        reg [7:0]     prev_count;
        reg [7:0]     pin_count;
        reg           cur_raw;
        reg           pin_before;
        reg           want_raw;
        reg           want_pin;
        begin
            eq_seen      = 0;
            eq_in_set    = 0;
            eq_level_bad = 0;
            raw_bad      = 0;
            pin_bad      = 0;
            both_low_gap = 0;
            // 外脚经 deadtime_insert 一级寄存：沿前 pwm_p 对应两拍前 count 的裁决。
            // 先空转两拍建立 pin_count 基线，避开 reload 后的流水线建立期。
            @(posedge clk);
            #1;
            prev_count = count_out;
            @(posedge clk);
            #1;
            pin_count  = prev_count;
            prev_count = count_out;
            for (cyc = 0; cyc < 2; cyc = cyc + 1) begin
                for (tick = 0; tick < per; tick = tick + 1) begin
                    pin_before = pwm_p;            // 沿前外脚：寄存的是两拍前裁决
                    if (pin_before === 1'b0 && pwm_n === 1'b0)
                        both_low_gap = both_low_gap + 1;
                    @(posedge clk);
                    #1;
                    cur_count = count_out;         // 本拍 count
                    cur_raw   = raw_high;          // 组合比较钩，按本拍 count 裁决
                    want_raw  = ref_high(cur_count, dty);
                    want_pin  = ref_high(pin_count, dty);
                    if (cur_raw !== want_raw) raw_bad = raw_bad + 1;
                    if (ded == 4'd0 && pin_before !== want_pin) pin_bad = pin_bad + 1;
                    if (cur_count == dty) begin
                        eq_seen = eq_seen + 1;
`ifdef DUTY_EQ_HIGH
                        // 等于仍算高：相等拍比较钩必须高，且计入高拍集合
                        if (cur_raw !== 1'b1) eq_level_bad = eq_level_bad + 1;
                        if (cur_raw === 1'b1) eq_in_set = eq_in_set + 1;
`else
                        // 严格小于才高：相等拍比较钩必须低，不得计入集合
                        if (cur_raw !== 1'b0) eq_level_bad = eq_level_bad + 1;
                        if (cur_raw === 1'b1) eq_in_set = eq_in_set + 1;
`endif
                    end
                    pin_count  = prev_count;
                    prev_count = cur_count;
                end
            end

            if (raw_bad != 0) begin
                $display("TB_FAIL %0s raw_mismatch=%0d", tag, raw_bad);
                failures = failures + 1;
            end
            if (pin_bad != 0) begin
                $display("TB_FAIL %0s pin_mismatch=%0d", tag, pin_bad);
                failures = failures + 1;
            end
            if (ded != 4'd0 && both_low_gap == 0) begin
                $display("TB_FAIL %0s no dead both-low window", tag);
                failures = failures + 1;
            end
            if (eq_seen != 2) begin
                $display("TB_FAIL %0s eq_seen=%0d want=2", tag, eq_seen);
                failures = failures + 1;
            end
`ifdef DUTY_EQ_HIGH
            if (eq_level_bad != 0 || eq_in_set != 2) begin
                $display("TB_FAIL %0s loose eq_bad=%0d eq_in_set=%0d want 0/2",
                         tag, eq_level_bad, eq_in_set);
                failures = failures + 1;
            end
`else
            if (eq_level_bad != 0 || eq_in_set != 0) begin
                $display("TB_FAIL %0s strict eq_bad=%0d eq_in_set=%0d want 0/0",
                         tag, eq_level_bad, eq_in_set);
                failures = failures + 1;
            end
`endif
        end
    endtask

    // 零占空对照：整段窗口里比较钩与外脚都不得出现任何高拍
    task check_zero_duty;
        input [7:0] per;
        integer     tick;
        integer     bad_high;
        reg         pin_before;
        reg         cur_raw;
        begin
            bad_high = 0;
            for (tick = 0; tick < (2 * per); tick = tick + 1) begin
                pin_before = pwm_p;
                @(posedge clk);
                #1;
                cur_raw = raw_high;
                if (pin_before === 1'b1 || cur_raw === 1'b1)
                    bad_high = bad_high + 1;
            end
            if (bad_high != 0) begin
                $display("TB_FAIL zero duty unexpected highs=%0d", bad_high);
                failures = failures + 1;
            end
        end
    endtask

    initial begin
        #20 rst_n = 1;
        @(posedge clk);

        // 样本一：占空更矮（period=16 duty=3，相等拍早早出现）
        reload(8'd16, 8'd3, 4'd0);
        collect("duty_low", 16, 3, 0);

        // 样本二：占空更高（period=16 duty=12，相等拍贴近回绕）
        reload(8'd16, 8'd12, 4'd0);
        collect("duty_high", 16, 12, 0);

        // 样本三：周期缩短，相等拍出现更密集（period=8 duty=3）
        reload(8'd8, 8'd3, 4'd0);
        collect("period_short", 8, 3, 0);

        // 样本四：相等拍靠近死区同低窗口（period=16 duty=4 dead=3）
        reload(8'd16, 8'd4, 4'd3);
        collect("near_dead", 16, 4, 3);

        // 对照：占空设定为零，任一口径都不得冒出高拍
        reload(8'd16, 8'd0, 4'd0);
        check_zero_duty(16);

        if (failures == 0) begin
`ifdef DUTY_EQ_HIGH
            $display("TB_PASS eq rule=comp_loose equality_tick=high_in_set");
`else
            $display("TB_PASS eq rule=comp_strict equality_tick=low_excluded");
`endif
            $finish;
        end
        $display("TB_FAIL eq failures=%0d", failures);
        $finish;
    end
endmodule
