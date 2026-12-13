`default_nettype none

// M0逐字节访问的SPI主机。单一系统时钟，通过使能产生SD时钟。
// 这里只传输字节，不生成写卡命令；初始化和只读命令由Bootloader负责。
module SdSpi (
    input  logic        Clk,
    input  logic        ResetN,
    input  logic        WriteValid,
    input  logic [15:0] WriteAddr,
    input  logic [31:0] WriteData,
    output logic        WriteError,
    input  logic [15:0] ReadAddr,
    output logic [31:0] ReadData,
    output logic        ReadError,
    output logic        SdClk,
    output logic        SdCsN,
    output logic        SdMosi,
    input  logic        SdMiso
);
    logic [7:0] Divider, Counter, TxShift, RxShift, Received;
    logic [2:0] BitIndex;
    logic Busy;
    (* ASYNC_REG = "TRUE" *) logic MisoMeta, MisoSync;

    assign SdMosi = Busy ? TxShift[7] : 1'b1;
    always_comb begin
        WriteError = 1'b1;
        case (WriteAddr)
            16'h0120: WriteError = Busy || (WriteData & 32'hffff00fe) != 0;
            16'h0124: WriteError = Busy || WriteData[31:8] != 0;
            default: begin end
        endcase
        ReadError = 1'b0;
        ReadData = 0;
        case (ReadAddr)
            16'h0120: ReadData = {16'd0, Divider, 7'd0, SdCsN};
            16'h0124: ReadData = {24'd0, Received};
            16'h0128: ReadData = {31'd0, Busy};
            default: ReadError = 1'b1;
        endcase
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            MisoMeta <= 1'b1;
            MisoSync <= 1'b1;
        end else begin
            MisoMeta <= SdMiso;
            MisoSync <= MisoMeta;
        end
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            SdClk <= 0;
            SdCsN <= 1;
            Divider <= 179;
            Counter <= 0;
            TxShift <= 8'hff;
            RxShift <= 0;
            Received <= 8'hff;
            BitIndex <= 0;
            Busy <= 0;
        end else begin
            if (WriteValid && !WriteError) begin
                if (WriteAddr == 16'h0120) begin
                    SdCsN <= WriteData[0];
                    Divider <= WriteData[15:8];
                end else begin
                    TxShift <= WriteData[7:0];
                    RxShift <= 0;
                    BitIndex <= 7;
                    Counter <= Divider;
                    Busy <= 1;
                end
            end
            if (Busy) begin
                if (Counter != 0) Counter <= Counter - 1'b1;
                else begin
                    Counter <= Divider;
                    SdClk <= !SdClk;
                    if (!SdClk) RxShift <= {RxShift[6:0], MisoSync};
                    else if (BitIndex == 0) begin
                        Busy <= 0;
                        Received <= RxShift;
                    end else begin
                        BitIndex <= BitIndex - 1'b1;
                        TxShift <= {TxShift[6:0], 1'b1};
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
