`default_nettype none
/* verilator lint_off UNUSEDSIGNAL */

// CPU 取指和栈访问留在本地域；只有远端外设访问和 DMA 访问本地存储跨域。
module CpuMemoryBus #(
    parameter int unsigned SramBytes = 16384,
    parameter bit ProgramRomEnable = 1'b1,
    parameter string ProgramHex = ""
) (
    input  logic                 CpuClk,
    input  logic                 CpuResetN,
    input  AxiTypes::RequestT     CpuRequest,
    output AxiTypes::ResponseT    CpuResponse,
    input  logic                 DataClk,
    input  logic                 DataResetN,
    output AxiTypes::RequestT     PeripheralRequest,
    input  AxiTypes::ResponseT    PeripheralResponse,
    input  AxiTypes::RequestT     MemoryRequest,
    output AxiTypes::ResponseT    MemoryResponse
);
    AxiTypes::RequestT  MasterRequest  [2];
    AxiTypes::ResponseT MasterResponse [2];
    AxiTypes::RequestT  SlaveRequest   [8];
    AxiTypes::ResponseT SlaveResponse  [8];

    assign MasterRequest[0] = CpuRequest;
    assign CpuResponse      = MasterResponse[0];

    // 0/1 是本地 ROM/SRAM，其余有效地址统一经端口 6 发往高速域。
    AxiBus #(.SlotMap(32'h66666610)) ULocalBus (
        .Clk(CpuClk), .ResetN(CpuResetN),
        .MasterRequest(MasterRequest), .MasterResponse(MasterResponse),
        .SlaveRequest(SlaveRequest), .SlaveResponse(SlaveResponse)
    );
    AxiAsyncBridge UPeripheral (
        .SClk(CpuClk), .SResetN(CpuResetN),
        .SRequest(SlaveRequest[6]), .SResponse(SlaveResponse[6]),
        .MClk(DataClk), .MResetN(DataResetN),
        .MRequest(PeripheralRequest), .MResponse(PeripheralResponse)
    );
    AxiAsyncBridge UMemory (
        .SClk(DataClk), .SResetN(DataResetN),
        .SRequest(MemoryRequest), .SResponse(MemoryResponse),
        .MClk(CpuClk), .MResetN(CpuResetN),
        .MRequest(MasterRequest[1]), .MResponse(MasterResponse[1])
    );

    AxiSram #(.MemBytes(SramBytes), .BaseAddr(32'h20000000)) USram (
        .ACLK(CpuClk),
        .ARESETn(CpuResetN),
        .SAwValid(SlaveRequest[1].AwValid),
        .SAwAddr(SlaveRequest[1].AwAddr),
        .SAwSize(SlaveRequest[1].AwSize),
        .SAwBurst(SlaveRequest[1].AwBurst),
        .SAwLen(SlaveRequest[1].AwLen),
        .SWValid(SlaveRequest[1].WValid),
        .SWData(SlaveRequest[1].WData),
        .SWLast(SlaveRequest[1].WLast),
        .SBReady(SlaveRequest[1].BReady),
        .SArValid(SlaveRequest[1].ArValid),
        .SArAddr(SlaveRequest[1].ArAddr),
        .SArSize(SlaveRequest[1].ArSize),
        .SArBurst(SlaveRequest[1].ArBurst),
        .SArLen(SlaveRequest[1].ArLen),
        .SRReady(SlaveRequest[1].RReady),
        .SAwReady(SlaveResponse[1].AwReady),
        .SWReady(SlaveResponse[1].WReady),
        .SBValid(SlaveResponse[1].BValid),
        .SBResp(SlaveResponse[1].BResp),
        .SArReady(SlaveResponse[1].ArReady),
        .SRValid(SlaveResponse[1].RValid),
        .SRData(SlaveResponse[1].RData),
        .SRResp(SlaveResponse[1].RResp),
        .SRLast(SlaveResponse[1].RLast)
    );

    if (ProgramRomEnable) begin : GRom
    AxiRom #(.MemBytes(16384), .BaseAddr(32'h00000000), .HexFile(ProgramHex)) URom (
        .ACLK(CpuClk),
        .ARESETn(CpuResetN),
        .SAwValid(SlaveRequest[0].AwValid),
        .SAwAddr(SlaveRequest[0].AwAddr),
        .SAwSize(SlaveRequest[0].AwSize),
        .SAwBurst(SlaveRequest[0].AwBurst),
        .SAwLen(SlaveRequest[0].AwLen),
        .SWValid(SlaveRequest[0].WValid),
        .SWData(SlaveRequest[0].WData),
        .SWLast(SlaveRequest[0].WLast),
        .SBReady(SlaveRequest[0].BReady),
        .SArValid(SlaveRequest[0].ArValid),
        .SArAddr(SlaveRequest[0].ArAddr),
        .SArSize(SlaveRequest[0].ArSize),
        .SArBurst(SlaveRequest[0].ArBurst),
        .SArLen(SlaveRequest[0].ArLen),
        .SRReady(SlaveRequest[0].RReady),
        .SAwReady(SlaveResponse[0].AwReady),
        .SWReady(SlaveResponse[0].WReady),
        .SBValid(SlaveResponse[0].BValid),
        .SBResp(SlaveResponse[0].BResp),
        .SArReady(SlaveResponse[0].ArReady),
        .SRValid(SlaveResponse[0].RValid),
        .SRData(SlaveResponse[0].RData),
        .SRResp(SlaveResponse[0].RResp),
        .SRLast(SlaveResponse[0].RLast)
    );
    end else begin : GNoRom
    AxiErrorSlave UError (
        .ACLK(CpuClk),
        .ARESETn(CpuResetN),
        .SAwValid(SlaveRequest[0].AwValid),
        .SAwAddr(SlaveRequest[0].AwAddr),
        .SAwSize(SlaveRequest[0].AwSize),
        .SAwBurst(SlaveRequest[0].AwBurst),
        .SAwLen(SlaveRequest[0].AwLen),
        .SWValid(SlaveRequest[0].WValid),
        .SWData(SlaveRequest[0].WData),
        .SWLast(SlaveRequest[0].WLast),
        .SBReady(SlaveRequest[0].BReady),
        .SArValid(SlaveRequest[0].ArValid),
        .SArAddr(SlaveRequest[0].ArAddr),
        .SArSize(SlaveRequest[0].ArSize),
        .SArBurst(SlaveRequest[0].ArBurst),
        .SArLen(SlaveRequest[0].ArLen),
        .SRReady(SlaveRequest[0].RReady),
        .SAwReady(SlaveResponse[0].AwReady),
        .SWReady(SlaveResponse[0].WReady),
        .SBValid(SlaveResponse[0].BValid),
        .SBResp(SlaveResponse[0].BResp),
        .SArReady(SlaveResponse[0].ArReady),
        .SRValid(SlaveResponse[0].RValid),
        .SRData(SlaveResponse[0].RData),
        .SRResp(SlaveResponse[0].RResp),
        .SRLast(SlaveResponse[0].RLast)
    );
    end

    for (genvar Slot = 2; Slot < 8; Slot++) begin : GUnused
        if (Slot != 6) begin : GNotForwarded
            assign SlaveResponse[Slot] = '0;
        end
    end
endmodule

/* verilator lint_on UNUSEDSIGNAL */
`default_nettype wire
