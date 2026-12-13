`default_nettype none

// 同时触发八路转换，按 RD 顺序读回；输出整组数据，堵塞时保持旧组。
// 溢出或 BUSY 超时会停采，清错后才能继续，避免悄悄改变采样间隔。
module AdcReader #(
    parameter int unsigned ClockHz = 72000000,
    parameter int unsigned SampleHz = 200000,
    parameter int unsigned ReadCycles = 3,
    parameter int unsigned ResetCycles = 8
) (
    input  logic               Clk,
    input  logic               ResetN,
    input  logic               Run,
    input  logic               ClearStatus,
    input  logic        [15:0] AdcData,
    input  logic               AdcBusy,
    input  logic               AdcFirst,
    output logic               AdcCsN,
    output logic               AdcReadN,
    output logic               AdcConvst,
    output logic               AdcReset,
    output logic               MValid,
    input  logic               MReady,
    output logic signed [15:0] Samples [0:7],
    output logic        [31:0] FrameId,
    output logic               Busy,
    output logic        [2:0]  Error
);
    localparam int unsigned Period = ClockHz / SampleHz;
    typedef enum logic [3:0] {
        ResetHigh, ResetWait, Idle, ConvertLow, WaitBusy, WaitDone,
        SelectData, ReadLow, ReadHigh, Publish
    } StateType;
    StateType State;
    (* ASYNC_REG = "TRUE" *) logic BusyMeta, BusySync;
    logic [31:0] Interval, Timer, NextFrame;
    logic [2:0] Channel;
    logic signed [15:0] Capture [0:7];
    logic FirstBad;

    assign Busy = State != Idle || MValid;
    assign AdcCsN = !(State inside {SelectData, ReadLow, ReadHigh, Publish});
    assign AdcReadN = State != ReadLow;
    assign AdcConvst = State != ConvertLow;
    assign AdcReset = State == ResetHigh;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            BusyMeta <= 1'b0;
            BusySync <= 1'b0;
        end else begin
            BusyMeta <= AdcBusy;
            BusySync <= BusyMeta;
        end
    end

    // 数据只在完成读回后使用，不需要逐位复位；有效位由控制状态负责。

    always_ff @(posedge Clk) begin
        if (State == ReadLow && Timer == ReadCycles - 1)
            Capture[Channel] <= $signed(AdcData);
        if (State == Publish && !FirstBad && (!MValid || MReady))
            for (int Index = 0; Index < 8; Index++)
                Samples[Index] <= Capture[Index];
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            State <= ResetHigh;
            Timer <= 0;
            Interval <= 0;
            NextFrame <= 0;
            Channel <= 0;
            MValid <= 1'b0;
            FrameId <= 0;
            Error <= 0;
            FirstBad <= 1'b0;
        end else begin
            if (MValid && MReady)
                MValid <= 1'b0;
            if (ClearStatus && !Run && State == Idle) begin
                Error <= 0;
                if (Error != 0) begin
                    State <= ResetHigh;
                    Timer <= 0;
                end
            end
            if (!Run || Error != 0)
                Interval <= 0;
            else if (Interval == Period - 1)
                Interval <= 0;
            else
                Interval <= Interval + 1;
            if (Run && Error == 0 && Interval == Period - 1 && State != Idle)
                Error[0] <= 1'b1;
            if (!(ClearStatus && !Run && State == Idle && Error != 0))
                Timer <= Timer + 1;
            case (State)
                ResetHigh: if (Timer == ResetCycles - 1) begin
                    State <= ResetWait;
                    Timer <= 0;
                end
                ResetWait: if (Timer == ResetCycles - 1) begin
                    State <= Idle;
                    Timer <= 0;
                end
                Idle: begin
                    Timer <= 0;
                    if (Run && Error == 0 && Interval == Period - 1) begin
                        State <= ConvertLow;
                        FirstBad <= 1'b0;
                    end
                end
                ConvertLow: if (Timer == ReadCycles - 1) begin
                    State <= WaitBusy;
                    Timer <= 0;
                end
                WaitBusy: if (BusySync) begin
                    State <= WaitDone;
                    Timer <= 0;
                end else if (Timer >= Period) begin
                    Error[1] <= 1'b1;
                    State <= Idle;
                end
                WaitDone: if (!BusySync) begin
                    State <= SelectData;
                    Channel <= 0;
                    Timer <= 0;
                end else if (Timer >= Period) begin
                    Error[1] <= 1'b1;
                    State <= Idle;
                end
                SelectData: if (Timer == ReadCycles - 1) begin
                    State <= ReadLow;
                    Timer <= 0;
                end
                ReadLow: if (Timer == ReadCycles - 1) begin
                    // 数据和 FRSTDATA 都由本模块 RD 控制，在稳定窗口一起锁存。
                    if (AdcFirst != (Channel == 0))
                        FirstBad <= 1'b1;
                    State <= ReadHigh;
                    Timer <= 0;
                end
                ReadHigh: if (Timer == ReadCycles - 2) begin
                    Timer <= 0;
                    if (Channel == 7)
                        State <= Publish;
                    else begin
                        Channel <= Channel + 1'b1;
                        State <= ReadLow;
                    end
                end
                Publish: begin
                    NextFrame <= NextFrame + 1;
                    if (FirstBad)
                        Error[2] <= 1'b1;
                    else if (MValid && !MReady)
                        Error[0] <= 1'b1;
                    else begin
                        FrameId <= NextFrame;
                        MValid <= 1'b1;
                    end
                    State <= Idle;
                    Timer <= 0;
                end
                default: begin
                    State <= ResetHigh;
                    Timer <= 0;
                end
            endcase
        end
    end

    initial begin
        assert (Period >= 64 && ReadCycles >= 2 && ResetCycles >= 4)
            else $fatal(1, "ADC clock/timing parameters are too short");
    end

endmodule

`default_nettype wire
