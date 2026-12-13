// 行为模型只响应物理转换/RD 信号，不直接写 DUT 内存。
module AdcModel #(
    parameter bit SquareMode = 0,
    // 本模型在RD之后下一拍响应；附加延迟用于检查引脚采样窗口。
    parameter realtime DataDelayNs = 0.0,
    parameter realtime FirstDelayNs = 0.0
) (
    input  logic          Clk,
    input  logic          ResetN,
    input  logic          Convst,
    input  logic          AdcReset,
    input  logic          CsN,
    input  logic          ReadN,
    input  logic          SuppressBusy,
    input  logic          WrongFirst,
    output logic          Busy,
    output logic [15:0]   Data,
    output logic          First
);
    logic ConvstPrevious, ReadPrevious;
    logic [15:0] DataPending;
    logic FirstPending;
    int Timer, Channel, Frame;
    if (DataDelayNs > 0.0) begin : GDataDelay
        assign #(DataDelayNs) Data = DataPending;
    end else begin : GDataDirect
        assign Data = DataPending;
    end
    if (FirstDelayNs > 0.0) begin : GFirstDelay
        assign #(FirstDelayNs) First = FirstPending;
    end else begin : GFirstDirect
        assign First = FirstPending;
    end
    function automatic logic [15:0] Sample(input int Group, input int Lane);
        // +/-10 V量程下3.3 V约为10813码；每50组翻转，200 ksample/s对应2 kHz。
        if (SquareMode) return Lane == 0 ? ((Group / 50) % 2 == 0 ? 16'd10813 : 16'd0) : 16'(-Lane*600);
        return 16'(2000 + Group * 14 - Lane * 600);
    endfunction
    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            ConvstPrevious <= 1'b1;
            ReadPrevious <= 1'b1;
            Timer <= 0;
            Channel <= 0;
            Frame <= -1;
            Busy <= 1'b0;
            DataPending <= 0;
            FirstPending <= 0;
        end else begin
            ConvstPrevious <= Convst;
            ReadPrevious <= ReadN;
            if (AdcReset) begin
                Busy <= 1'b0;
                Timer <= 0;
                Channel <= 0;
            end else begin
                if (Convst && !ConvstPrevious && !SuppressBusy) begin
                    Busy <= 1'b1;
                    Timer <= 302; // 72 MHz 下约 4.2 us，接近器件最大转换时间。
                    Channel <= 0;
                    Frame <= Frame + 1;
                end else if (Timer > 0) begin
                    Timer <= Timer - 1;
                    if (Timer == 1) Busy <= 1'b0;
                end
                if (!ReadN && ReadPrevious) begin
                    DataPending <= Sample(Frame, Channel);
                    FirstPending <= (Channel == 0) ^ WrongFirst;
                    Channel <= Channel + 1;
                end
            end
        end
    end
    // CS is checked separately so all eight reads belong to the same transaction.
    always @(posedge Clk)
        if (ResetN && !ReadN && CsN) $fatal(1, "ADC RD asserted while CS inactive");
endmodule
