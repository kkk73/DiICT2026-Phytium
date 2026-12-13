`default_nettype none

// DMA 数据存储：独立读写通路，共用双端口 BRAM。读输出有两级存储，
// 一个保存同步 RAM 返回值，一个保持 AXI 响应；连续 burst 可每拍返回一字。
module AxiDataMemory #(
    parameter int unsigned MemBytes = 16384,
    parameter logic [31:0] BaseAddr = 32'h60000000
) (
    input  logic                Clk,
    input  logic                ResetN,
    input  AxiTypes::RequestT    Request,
    output AxiTypes::ResponseT   Response
);
    localparam int AddrBits = $clog2(MemBytes / 4);
    localparam logic [31:0] LastAddr = BaseAddr + MemBytes - 1;
    logic WriteActive, WriteResponse;
    logic [31:0] WriteAddr;
    logic [2:0] WriteSize;
    logic [1:0] WriteBurst, WriteError, WriteResult;
    logic [7:0] WriteLen;
    logic [8:0] WriteCount;
    logic WriteBad;
    logic [3:0] WriteMask;
    logic [AddrBits-1:0] WriteWord;
    logic [31:0] WriteData;

    logic ReadActive, PendingValid, OutputValid;
    logic [31:0] ReadAddr, OutputData;
    logic [2:0] ReadSize, PendingSize;
    logic [1:0] ReadBurst, ReadError, PendingLane, PendingError, OutputError;
    logic [8:0] ReadRemain;
    logic PendingLast, OutputLast;
    logic [31:0] RamData, IssueAddr;
    logic [2:0] IssueSize;
    logic [1:0] IssueError;
    logic IssueLast, Issue, OutputSpace, PendingSpace, ArFire, AwFire, WFire;
    logic [7:0] RamByte0, RamByte1, RamByte2, RamByte3;
    logic [AddrBits-1:0] ReadWord;

    function automatic logic [1:0] ShapeError(
        input logic [31:0] Addr,
        input logic [2:0] Size,
        input logic [1:0] Burst,
        input logic [7:0] Len
    );
        logic [12:0] Bytes, PageEnd;
        logic Aligned;
        begin
            Bytes = Burst == 2'b01 ? (({5'd0, Len} + 13'd1) << Size) : (13'd1 << Size);
            PageEnd = {1'b0, Addr[11:0]} + Bytes - 13'd1;
            Aligned = Size == 0 || (Size == 1 && !Addr[0]) || (Size == 2 && Addr[1:0] == 0);
            if (Addr < BaseAddr || Addr > LastAddr)
                ShapeError = 2'b11;
            else if (Size > 2 || !Aligned || Burst > 1 || PageEnd[12] ||
                     {Addr[31:12], PageEnd[11:0]} > LastAddr)
                ShapeError = 2'b10;
            else
                ShapeError = 2'b00;
        end
    endfunction

    function automatic logic [3:0] ByteMask(input logic [2:0] Size, input logic [1:0] Lane);
        case (Size)
            0: ByteMask = 4'b0001 << Lane;
            1: ByteMask = 4'b0011 << {Lane[1], 1'b0};
            default: ByteMask = 4'b1111;
        endcase
    endfunction

    function automatic logic [31:0] RightAligned(
        input logic [31:0] Data,
        input logic [2:0] Size,
        input logic [1:0] Lane
    );
        case (Size)
            0: RightAligned = {24'd0, 8'(Data >> {Lane, 3'b000})};
            1: RightAligned = Lane[1] ? {16'd0, Data[31:16]} : {16'd0, Data[15:0]};
            default: RightAligned = Data;
        endcase
    endfunction

    assign Response.AwReady = ResetN && !WriteActive && !WriteResponse;
    assign Response.WReady  = ResetN && WriteActive;
    assign Response.BValid  = ResetN && WriteResponse;
    assign Response.BResp   = WriteResult;
    assign Response.ArReady = ResetN && !ReadActive && !PendingValid && !OutputValid;
    assign Response.RValid  = ResetN && OutputValid;
    assign Response.RData   = OutputData;
    assign Response.RResp   = OutputError;
    assign Response.RLast   = OutputLast;
    assign AwFire = Request.AwValid && Response.AwReady;
    assign WFire  = Request.WValid && Response.WReady;
    assign ArFire = Request.ArValid && Response.ArReady;

    assign OutputSpace = !OutputValid || Request.RReady;
    assign PendingSpace = !PendingValid || OutputSpace;
    assign Issue = ArFire || (ReadActive && ReadRemain != 0 && PendingSpace);
    assign IssueAddr = ArFire ? Request.ArAddr : ReadAddr;
    assign IssueSize = ArFire ? Request.ArSize : ReadSize;
    assign IssueError = ArFire ? ShapeError(Request.ArAddr, Request.ArSize, Request.ArBurst, Request.ArLen) : ReadError;
    assign IssueLast = ArFire ? Request.ArLen == 0 : ReadRemain == 1;
    assign ReadWord = AddrBits'((IssueAddr - BaseAddr) >> 2);
    assign RamData = {RamByte3, RamByte2, RamByte1, RamByte0};

    SramStorage #(.Depth(MemBytes / 4)) UStorage (
        .ACLK(Clk),
        .RdEn(Issue && IssueError == 0 && ResetN), .RdAddr(ReadWord),
        .RdData0(RamByte0), .RdData1(RamByte1), .RdData2(RamByte2), .RdData3(RamByte3),
        .WrEn0(WriteMask[0]), .WrEn1(WriteMask[1]), .WrEn2(WriteMask[2]), .WrEn3(WriteMask[3]),
        .WrAddr(WriteWord),
        .WrData0(WriteData[7:0]), .WrData1(WriteData[15:8]),
        .WrData2(WriteData[23:16]), .WrData3(WriteData[31:24])
    );

    // 写口先保存地址、字节使能和数据；最后一个 W 的提交与 B 握手在同一拍或更早完成。
    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            WriteActive   <= 1'b0;
            WriteResponse <= 1'b0;
            WriteAddr     <= '0;
            WriteSize     <= '0;
            WriteBurst    <= '0;
            WriteError    <= '0;
            WriteResult   <= '0;
            WriteLen      <= '0;
            WriteCount    <= '0;
            WriteBad      <= 1'b0;
            WriteMask     <= '0;
        end else begin
            WriteMask <= '0;
            if (WriteResponse && Request.BReady) WriteResponse <= 1'b0;
            if (AwFire) begin
                WriteActive <= 1'b1;
                WriteAddr   <= Request.AwAddr;
                WriteSize   <= Request.AwSize;
                WriteBurst  <= Request.AwBurst;
                WriteLen    <= Request.AwLen;
                WriteCount  <= '0;
                WriteError  <= ShapeError(Request.AwAddr, Request.AwSize, Request.AwBurst, Request.AwLen);
                WriteBad    <= 1'b0;
            end
            if (WFire) begin
                if (WriteError == 0) WriteMask <= ByteMask(WriteSize, WriteAddr[1:0]);
                WriteBad <= WriteBad || Request.WLast != (WriteCount == {1'b0, WriteLen});
                if (Request.WLast || WriteCount == {1'b0, WriteLen}) begin
                    WriteActive   <= 1'b0;
                    WriteResponse <= 1'b1;
                    WriteResult   <= WriteError != 0 ? WriteError :
                        ((WriteBad || Request.WLast != (WriteCount == {1'b0, WriteLen})) ? 2'b10 : 2'b00);
                end else begin
                    WriteCount <= WriteCount + 9'd1;
                    if (WriteBurst == 1) WriteAddr <= WriteAddr + (32'd1 << WriteSize);
                end
            end
        end
    end

    always_ff @(posedge Clk) begin
        if (WFire) begin
            WriteWord <= AddrBits'((WriteAddr - BaseAddr) >> 2);
            WriteData <= Request.WData;
        end
        if (OutputSpace && PendingValid) begin
            OutputData <= PendingError == 0 ? RightAligned(RamData, PendingSize, PendingLane) : 32'd0;
        end
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            ReadActive  <= 1'b0;
            PendingValid <= 1'b0;
            OutputValid <= 1'b0;
            ReadAddr    <= '0;
            ReadSize    <= '0;
            ReadBurst   <= '0;
            ReadError   <= '0;
            ReadRemain  <= '0;
            PendingSize <= '0;
            PendingLane <= '0;
            PendingError <= '0;
            PendingLast <= 1'b0;
            OutputError <= '0;
            OutputLast  <= 1'b0;
        end else begin
            if (OutputSpace) begin
                OutputValid <= PendingValid;
                if (PendingValid) begin
                    OutputError <= PendingError;
                    OutputLast  <= PendingLast;
                end
            end
            if (PendingSpace) begin
                PendingValid <= Issue;
                if (Issue) begin
                    PendingSize  <= IssueSize;
                    PendingLane  <= IssueAddr[1:0];
                    PendingError <= IssueError;
                    PendingLast  <= IssueLast;
                end
            end
            if (ArFire) begin
                ReadActive <= 1'b1;
                ReadSize   <= Request.ArSize;
                ReadBurst  <= Request.ArBurst;
                ReadError  <= IssueError;
                ReadRemain <= {1'b0, Request.ArLen};
                ReadAddr   <= Request.ArAddr + (Request.ArBurst == 1 ? 32'd1 << Request.ArSize : 32'd0);
            end else if (Issue) begin
                ReadRemain <= ReadRemain - 9'd1;
                if (ReadBurst == 1) ReadAddr <= ReadAddr + (32'd1 << ReadSize);
            end
            if (OutputValid && Request.RReady && OutputLast) ReadActive <= 1'b0;
        end
    end

    initial begin
        assert (MemBytes >= 4096 && (MemBytes & (MemBytes - 1)) == 0 && BaseAddr[11:0] == 0)
            else $fatal(1, "Data memory must use a power-of-two size and a 4 KiB aligned base");
    end
endmodule

`default_nettype wire
