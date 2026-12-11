// 占空比较：裁决计数与占空设定恰好相等那一拍的电平归属
//
// 口径由宏 DUTY_EQ_HIGH 决定，两路口径在相等拍上必须互斥：
//   未定义 DUTY_EQ_HIGH（comp_strict · 严格小于才高）：
//       count <  duty 才高；count == duty 那一拍高侧回落为低，
//       本圈高拍集合不含相等拍。
//   定义 DUTY_EQ_HIGH（comp_loose · 等于仍算高）：
//       count <= duty 算高；count == duty 那一拍高侧维持高电平，
//       本圈高拍集合必须纳入相等拍。
// 零占空对照在两种口径下都不得冒出任何高拍：
//   duty==0 时 (count <= 0) 只可能在 count==0 为真，已显式按零拍处理为低。
module duty_compare (
    input  wire [7:0] count,
    input  wire [7:0] duty,
    output wire       high
);
`ifdef DUTY_EQ_HIGH
    // 等于仍算高：duty==0 时任何计数拍都不给高
    assign high = (duty != 8'd0) && (count <= duty);
`else
    // 严格小于才高：相等拍归低
    assign high = (count < duty);
`endif
endmodule
