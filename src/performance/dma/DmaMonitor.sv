`default_nettype none

// 公共搬运接口的只读观察模块。计数自显式清零后累计，不反馈功能控制。
// Count[0]只统计payload执行周期；描述符读取不属于payload，但计入TotalReadBeats。
module DmaMonitor #(
    parameter bit Enable = 1'b1
) (
    // Inputs intentionally disappear when the monitor is disabled.
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic         Clk,
    input  logic         ResetN,
    input  logic         Clear,
    input  logic         Active,
    input  logic [20:0]  EventFlags,
    input  logic         ReadEvent,
    input  logic         WriteEvent,
    input  logic [4:0]   WriteBeats,
    input  logic         PayloadEvent,
    input  logic [8:0]   PayloadBytes,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0]  Count [0:20],
    output logic [31:0]  TotalPayload,
    output logic [31:0]  TotalReadBeats,
    output logic [31:0]  TotalWriteBeats,
    output logic [31:0]  TotalWaitCycles
);
    generate if (Enable) begin : GEnabled
        logic              ActiveReg, ClearReg;
        logic [20:0]       EventsReg;
        // 观察信号先寄存，避免统计加法器加载到控制关键路径上。
        always_ff @(posedge Clk or negedge ResetN) begin
            if (!ResetN) begin
                ActiveReg <= 0; ClearReg <= 0; EventsReg <= 0;
            end else begin
                ActiveReg <= Active;
                ClearReg <= Clear;
                EventsReg <= EventFlags;
            end
        end
        always_ff @(posedge Clk or negedge ResetN) begin
            if (!ResetN) begin
                for (int Index = 0; Index < 21; Index++) Count[Index] <= 0;
            end else if (ClearReg) begin
                for (int Index = 0; Index < 21; Index++) Count[Index] <= 0;
            end else begin
                if (ActiveReg && !(&Count[0])) Count[0] <= Count[0] + 1'b1;
                for (int Index = 1; Index < 21; Index++) begin
                    if (ActiveReg && EventsReg[Index] && !(&Count[Index]))
                        Count[Index] <= Count[Index] + 1'b1;
                end
            end
        end
        DmaPerfCounter UTotals (
            .ACLK(Clk), .ARESETn(ResetN), .ClearGlobal(Clear),
            .WaitEvt(Active && (EventFlags[4] || EventFlags[5] || EventFlags[7])),
            .ReadEvt(ReadEvent), .WriteEvt(WriteEvent), .WriteBeats(WriteBeats),
            .PayloadEvt(PayloadEvent), .PayloadBytes(PayloadBytes),
            .TotalPayload(TotalPayload), .TotalReadBeats(TotalReadBeats),
            .TotalWriteBeats(TotalWriteBeats), .TotalWaitCycles(TotalWaitCycles)
        );
    end else begin : GDisabled
        assign TotalPayload = 0;
        assign TotalReadBeats = 0;
        assign TotalWriteBeats = 0;
        assign TotalWaitCycles = 0;
        for (genvar Index = 0; Index < 21; Index++) begin : GZero
            assign Count[Index] = 0;
        end
    end endgenerate
endmodule

`default_nettype wire
