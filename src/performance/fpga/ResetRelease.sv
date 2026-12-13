`default_nettype none

// 异步拉低，保持至少 16 个本域时钟后再同步释放。
module ResetRelease (
    input  logic Clk,
    input  logic AsyncResetN,
    output logic ResetN
);
    (* ASYNC_REG = "TRUE" *) logic [15:0] ReleasePipe;
    always_ff @(posedge Clk or negedge AsyncResetN) begin
        if (!AsyncResetN)
            ReleasePipe <= '0;
        else
            ReleasePipe <= {ReleasePipe[14:0], 1'b1};
    end
    assign ResetN = ReleasePipe[15];
endmodule

`default_nettype wire
