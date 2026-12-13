`default_nettype none

// 类型包装只整理连接，不添加寄存器；地址检查和仲裁仍由自研 crossbar 完成。
module AxiBus #(
    parameter logic [7:0][3:0] SlotMap = 32'h76543210
) (
    input  logic                 Clk,
    input  logic                 ResetN,
    input  AxiTypes::RequestT     MasterRequest  [2],
    output AxiTypes::ResponseT    MasterResponse [2],
    output AxiTypes::RequestT     SlaveRequest   [8],
    input  AxiTypes::ResponseT    SlaveResponse  [8]
);
    logic [1:0]         MAwValid;
    logic [1:0][31:0]   MAwAddr;
    logic [1:0][2:0]    MAwSize;
    logic [1:0][1:0]    MAwBurst;
    logic [1:0][7:0]    MAwLen;
    logic [1:0]         MWValid;
    logic [1:0][31:0]   MWData;
    logic [1:0]         MWLast;
    logic [1:0]         MBReady;
    logic [1:0]         MArValid;
    logic [1:0][31:0]   MArAddr;
    logic [1:0][2:0]    MArSize;
    logic [1:0][1:0]    MArBurst;
    logic [1:0][7:0]    MArLen;
    logic [1:0]         MRReady;
    logic [1:0]         MAwReady;
    logic [1:0]         MWReady;
    logic [1:0]         MBValid;
    logic [1:0][1:0]    MBResp;
    logic [1:0]         MArReady;
    logic [1:0]         MRValid;
    logic [1:0][31:0]   MRData;
    logic [1:0][1:0]    MRResp;
    logic [1:0]         MRLast;
    logic [7:0]         SAwValid;
    logic [7:0][31:0]   SAwAddr;
    logic [7:0][2:0]    SAwSize;
    logic [7:0][1:0]    SAwBurst;
    logic [7:0][7:0]    SAwLen;
    logic [7:0]         SWValid;
    logic [7:0][31:0]   SWData;
    logic [7:0]         SWLast;
    logic [7:0]         SBReady;
    logic [7:0]         SArValid;
    logic [7:0][31:0]   SArAddr;
    logic [7:0][2:0]    SArSize;
    logic [7:0][1:0]    SArBurst;
    logic [7:0][7:0]    SArLen;
    logic [7:0]         SRReady;
    logic [7:0]         SAwReady;
    logic [7:0]         SWReady;
    logic [7:0]         SBValid;
    logic [7:0][1:0]    SBResp;
    logic [7:0]         SArReady;
    logic [7:0]         SRValid;
    logic [7:0][31:0]   SRData;
    logic [7:0][1:0]    SRResp;
    logic [7:0]         SRLast;

    for (genvar Master = 0; Master < 2; Master++) begin : GMaster
        assign MAwValid[Master] = MasterRequest[Master].AwValid;
        assign MAwAddr[Master] = MasterRequest[Master].AwAddr;
        assign MAwSize[Master] = MasterRequest[Master].AwSize;
        assign MAwBurst[Master] = MasterRequest[Master].AwBurst;
        assign MAwLen[Master] = MasterRequest[Master].AwLen;
        assign MWValid[Master] = MasterRequest[Master].WValid;
        assign MWData[Master] = MasterRequest[Master].WData;
        assign MWLast[Master] = MasterRequest[Master].WLast;
        assign MBReady[Master] = MasterRequest[Master].BReady;
        assign MArValid[Master] = MasterRequest[Master].ArValid;
        assign MArAddr[Master] = MasterRequest[Master].ArAddr;
        assign MArSize[Master] = MasterRequest[Master].ArSize;
        assign MArBurst[Master] = MasterRequest[Master].ArBurst;
        assign MArLen[Master] = MasterRequest[Master].ArLen;
        assign MRReady[Master] = MasterRequest[Master].RReady;
        assign MasterResponse[Master].AwReady = MAwReady[Master];
        assign MasterResponse[Master].WReady = MWReady[Master];
        assign MasterResponse[Master].BValid = MBValid[Master];
        assign MasterResponse[Master].BResp = MBResp[Master];
        assign MasterResponse[Master].ArReady = MArReady[Master];
        assign MasterResponse[Master].RValid = MRValid[Master];
        assign MasterResponse[Master].RData = MRData[Master];
        assign MasterResponse[Master].RResp = MRResp[Master];
        assign MasterResponse[Master].RLast = MRLast[Master];
    end

    for (genvar Slave = 0; Slave < 8; Slave++) begin : GSlave
        assign SlaveRequest[Slave].AwValid = SAwValid[Slave];
        assign SlaveRequest[Slave].AwAddr = SAwAddr[Slave];
        assign SlaveRequest[Slave].AwSize = SAwSize[Slave];
        assign SlaveRequest[Slave].AwBurst = SAwBurst[Slave];
        assign SlaveRequest[Slave].AwLen = SAwLen[Slave];
        assign SlaveRequest[Slave].WValid = SWValid[Slave];
        assign SlaveRequest[Slave].WData = SWData[Slave];
        assign SlaveRequest[Slave].WLast = SWLast[Slave];
        assign SlaveRequest[Slave].BReady = SBReady[Slave];
        assign SlaveRequest[Slave].ArValid = SArValid[Slave];
        assign SlaveRequest[Slave].ArAddr = SArAddr[Slave];
        assign SlaveRequest[Slave].ArSize = SArSize[Slave];
        assign SlaveRequest[Slave].ArBurst = SArBurst[Slave];
        assign SlaveRequest[Slave].ArLen = SArLen[Slave];
        assign SlaveRequest[Slave].RReady = SRReady[Slave];
        assign SAwReady[Slave] = SlaveResponse[Slave].AwReady;
        assign SWReady[Slave] = SlaveResponse[Slave].WReady;
        assign SBValid[Slave] = SlaveResponse[Slave].BValid;
        assign SBResp[Slave] = SlaveResponse[Slave].BResp;
        assign SArReady[Slave] = SlaveResponse[Slave].ArReady;
        assign SRValid[Slave] = SlaveResponse[Slave].RValid;
        assign SRData[Slave] = SlaveResponse[Slave].RData;
        assign SRResp[Slave] = SlaveResponse[Slave].RResp;
        assign SRLast[Slave] = SlaveResponse[Slave].RLast;
    end

    AxiCrossbar #(.SlotMap(SlotMap), .FastAddressCheck(1'b1)) UCrossbar (
        .ACLK(Clk),
        .ARESETn(ResetN),
        .MAwValid(MAwValid),
        .MAwAddr(MAwAddr),
        .MAwSize(MAwSize),
        .MAwBurst(MAwBurst),
        .MAwLen(MAwLen),
        .MWValid(MWValid),
        .MWData(MWData),
        .MWLast(MWLast),
        .MBReady(MBReady),
        .MArValid(MArValid),
        .MArAddr(MArAddr),
        .MArSize(MArSize),
        .MArBurst(MArBurst),
        .MArLen(MArLen),
        .MRReady(MRReady),
        .MAwReady(MAwReady),
        .MWReady(MWReady),
        .MBValid(MBValid),
        .MBResp(MBResp),
        .MArReady(MArReady),
        .MRValid(MRValid),
        .MRData(MRData),
        .MRResp(MRResp),
        .MRLast(MRLast),
        .SAwValid(SAwValid),
        .SAwAddr(SAwAddr),
        .SAwSize(SAwSize),
        .SAwBurst(SAwBurst),
        .SAwLen(SAwLen),
        .SWValid(SWValid),
        .SWData(SWData),
        .SWLast(SWLast),
        .SBReady(SBReady),
        .SArValid(SArValid),
        .SArAddr(SArAddr),
        .SArSize(SArSize),
        .SArBurst(SArBurst),
        .SArLen(SArLen),
        .SRReady(SRReady),
        .SAwReady(SAwReady),
        .SWReady(SWReady),
        .SBValid(SBValid),
        .SBResp(SBResp),
        .SArReady(SArReady),
        .SRValid(SRValid),
        .SRData(SRData),
        .SRResp(SRResp),
        .SRLast(SRLast)
    );
endmodule

`default_nettype wire
