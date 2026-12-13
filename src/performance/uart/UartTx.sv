// UART transmit serializer. FIFO dequeue and serial timing remain in the
// peripheral clock domain and use the same 16x oversampling tick as before.
module UartTx (
    input logic         Clk,
    input logic         ResetN,
    input logic         EnableLocal,
    input logic  [15:0] BaudDivLocal,
    input logic         ParityEnable,
    input logic         ParityOdd,
    input logic         FifoValid,
    input logic  [7:0]  FifoData,
    output logic        FifoReady,
    output logic        Busy,
    output logic        TxLocal
);
    logic        [7:0]  DataReg;
    logic               ParityBit;
    logic        [3:0]  BitIndex;
    logic        [3:0]  TotalBits;
    logic        [15:0] BaudCount;
    logic        [3:0]  OsCount;
    logic               Tick;

    assign Busy = TxActive;
    assign FifoReady = EnableLocal && !TxActive;
    assign Tick = TxActive && (BaudCount == BaudDivLocal);

    logic               TxActive;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            TxActive <= 1'b0;
            DataReg <= 8'b0;
            ParityBit <= 1'b0;
            BitIndex <= 4'b0;
            TotalBits <= 4'd10;
            BaudCount <= 16'b0;
            OsCount <= 4'b0;
        end else if (!EnableLocal) begin
            TxActive <= 1'b0;
            BaudCount <= 16'b0;
            BitIndex <= 4'b0;
            OsCount <= 4'b0;
        end else if (!TxActive) begin
            BaudCount <= 16'b0;
            OsCount <= 4'b0;
            if (FifoValid) begin
                TxActive <= 1'b1;
                DataReg <= FifoData;
                ParityBit <= ParityOdd ? ~(^FifoData) : ^FifoData;
                BitIndex <= 4'd0;
                TotalBits <= ParityEnable ? 4'd11 : 4'd10;
            end
        end else if (Tick) begin
            BaudCount <= 16'b0;
            if (OsCount == 4'd15) begin
                OsCount <= 4'b0;
                if (BitIndex == (TotalBits - 1'b1)) begin
                    TxActive <= 1'b0;
                    BitIndex <= 4'b0;
                end else begin
                    BitIndex <= BitIndex + 1'b1;
                end
            end else begin
                OsCount <= OsCount + 1'b1;
            end
        end else begin
            BaudCount <= BaudCount + 1'b1;
        end
    end

    always_comb begin
        TxLocal = 1'b1;
        if (TxActive) begin
            if (BitIndex == 4'd0) TxLocal = 1'b0;
            else if (BitIndex <= 4'd8) TxLocal = DataReg[BitIndex[2:0] - 3'd1];
            else if (TotalBits == 4'd11 && BitIndex == 4'd9) TxLocal = ParityBit;
            else TxLocal = 1'b1;
        end
    end
endmodule
