`default_nettype none

// 仅仲裁CPU/原32-bit通路和DMA宽口对数据BRAM的访问。
// 读写分别持有owner至RLAST/B；地址被阻塞时也保持选择。
module WideMemoryBus #(
    parameter int DataBits = 128
) (
    input  logic                Clk,
    input  logic                ResetN,
    input  AxiTypes::RequestT    NarrowRequest,
    output AxiTypes::ResponseT   NarrowResponse,
    input  WideTypes::RequestT   WideRequest,
    output WideTypes::ResponseT  WideResponse,
    output WideTypes::RequestT   MemoryRequest,
    input  WideTypes::ResponseT  MemoryResponse
);
    localparam int LaneBits = $clog2(DataBits/8);
    logic WriteLocked, WriteOwner, WriteAccepted, WriteNext;
    logic ReadLocked, ReadOwner, ReadAccepted, ReadNext;
    logic [LaneBits-1:0] WriteLane;
    logic [2:0] WriteSize;
    logic WriteIncrement;
    /* verilator lint_off UNUSEDSIGNAL */
    WideTypes::RequestT WriteRequest, ReadRequest;
    /* verilator lint_on UNUSEDSIGNAL */

    always_comb begin
        WriteRequest = WideRequest;
        ReadRequest = WideRequest;
        if (!WriteOwner) begin
            WriteRequest.AwValid = NarrowRequest.AwValid;
            WriteRequest.AwAddr = NarrowRequest.AwAddr;
            WriteRequest.AwSize = NarrowRequest.AwSize;
            WriteRequest.AwBurst = NarrowRequest.AwBurst;
            WriteRequest.AwLen = NarrowRequest.AwLen;
            WriteRequest.WValid = NarrowRequest.WValid;
            WriteRequest.WData = 128'(NarrowRequest.WData) << {WriteLane[LaneBits-1:2],5'd0};
            WriteRequest.WLast = NarrowRequest.WLast;
            WriteRequest.BReady = NarrowRequest.BReady;
        end
        if (!ReadOwner) begin
            ReadRequest.ArValid = NarrowRequest.ArValid;
            ReadRequest.ArAddr = NarrowRequest.ArAddr;
            ReadRequest.ArSize = NarrowRequest.ArSize;
            ReadRequest.ArBurst = NarrowRequest.ArBurst;
            ReadRequest.ArLen = NarrowRequest.ArLen;
            ReadRequest.RReady = NarrowRequest.RReady;
        end
        MemoryRequest = '0;
        MemoryRequest.AwValid = WriteLocked && !WriteAccepted && WriteRequest.AwValid;
        MemoryRequest.AwAddr = WriteRequest.AwAddr;
        MemoryRequest.AwSize = WriteRequest.AwSize;
        MemoryRequest.AwBurst = WriteRequest.AwBurst;
        MemoryRequest.AwLen = WriteRequest.AwLen;
        MemoryRequest.WValid = WriteLocked && WriteAccepted && WriteRequest.WValid;
        MemoryRequest.WData = WriteRequest.WData;
        MemoryRequest.WLast = WriteRequest.WLast;
        MemoryRequest.BReady = WriteLocked && WriteAccepted && WriteRequest.BReady;
        MemoryRequest.ArValid = ReadLocked && !ReadAccepted && ReadRequest.ArValid;
        MemoryRequest.ArAddr = ReadRequest.ArAddr;
        MemoryRequest.ArSize = ReadRequest.ArSize;
        MemoryRequest.ArBurst = ReadRequest.ArBurst;
        MemoryRequest.ArLen = ReadRequest.ArLen;
        MemoryRequest.RReady = ReadLocked && ReadAccepted && ReadRequest.RReady;

        NarrowResponse = '0;
        WideResponse = '0;
        if (WriteLocked) begin
            if (WriteOwner) begin
                WideResponse.AwReady = !WriteAccepted && MemoryResponse.AwReady;
                WideResponse.WReady = WriteAccepted && MemoryResponse.WReady;
                WideResponse.BValid = WriteAccepted && MemoryResponse.BValid;
                WideResponse.BResp = MemoryResponse.BResp;
            end else begin
                NarrowResponse.AwReady = !WriteAccepted && MemoryResponse.AwReady;
                NarrowResponse.WReady = WriteAccepted && MemoryResponse.WReady;
                NarrowResponse.BValid = WriteAccepted && MemoryResponse.BValid;
                NarrowResponse.BResp = MemoryResponse.BResp;
            end
        end
        if (ReadLocked) begin
            if (ReadOwner) begin
                WideResponse.ArReady = !ReadAccepted && MemoryResponse.ArReady;
                WideResponse.RValid = ReadAccepted && MemoryResponse.RValid;
                WideResponse.RData = MemoryResponse.RData;
                WideResponse.RResp = MemoryResponse.RResp;
                WideResponse.RLast = MemoryResponse.RLast;
            end else begin
                NarrowResponse.ArReady = !ReadAccepted && MemoryResponse.ArReady;
                NarrowResponse.RValid = ReadAccepted && MemoryResponse.RValid;
                NarrowResponse.RData = MemoryResponse.RData[31:0];
                NarrowResponse.RResp = MemoryResponse.RResp;
                NarrowResponse.RLast = MemoryResponse.RLast;
            end
        end
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            WriteLocked <= 0; WriteOwner <= 0; WriteAccepted <= 0; WriteNext <= 0;
            ReadLocked <= 0; ReadOwner <= 0; ReadAccepted <= 0; ReadNext <= 0;
            WriteLane <= 0; WriteSize <= 0; WriteIncrement <= 0;
        end else begin
            if (!WriteLocked && (NarrowRequest.AwValid || WideRequest.AwValid)) begin
                WriteLocked <= 1;
                WriteOwner <= WideRequest.AwValid && (!NarrowRequest.AwValid || WriteNext);
            end
            if (MemoryRequest.AwValid && MemoryResponse.AwReady) begin
                WriteAccepted <= 1;
                WriteLane <= MemoryRequest.AwAddr[LaneBits-1:0];
                WriteSize <= MemoryRequest.AwSize;
                WriteIncrement <= MemoryRequest.AwBurst == 1;
            end
            if (MemoryRequest.WValid && MemoryResponse.WReady && WriteIncrement)
                WriteLane <= WriteLane + (LaneBits'(1) << WriteSize);
            if (MemoryRequest.BReady && MemoryResponse.BValid) begin
                WriteLocked <= 0; WriteAccepted <= 0; WriteNext <= !WriteOwner;
            end
            if (!ReadLocked && (NarrowRequest.ArValid || WideRequest.ArValid)) begin
                ReadLocked <= 1;
                ReadOwner <= WideRequest.ArValid && (!NarrowRequest.ArValid || ReadNext);
            end
            if (MemoryRequest.ArValid && MemoryResponse.ArReady) ReadAccepted <= 1;
            if (MemoryRequest.RReady && MemoryResponse.RValid && MemoryResponse.RLast) begin
                ReadLocked <= 0; ReadAccepted <= 0; ReadNext <= !ReadOwner;
            end
        end
    end
endmodule
`default_nettype wire
