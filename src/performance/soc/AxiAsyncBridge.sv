`default_nettype none

// AXI 五个通道分别跨域，允许 AW/W 错开，读写同时推进，返回通道支持背压。
// 此桥不改变 burst、地址、响应或事务顺序。复位会丢弃队列，必须覆盖相连设备。
module AxiAsyncBridge (
    input  logic                SClk,
    input  logic                SResetN,
    input  AxiTypes::RequestT    SRequest,
    output AxiTypes::ResponseT   SResponse,
    input  logic                MClk,
    input  logic                MResetN,
    output AxiTypes::RequestT    MRequest,
    input  AxiTypes::ResponseT   MResponse
);
    AsyncFifo #(.Width(45)) UAw (
        .SClk(SClk), .SResetN(SResetN),
        .SValid(SRequest.AwValid), .SReady(SResponse.AwReady),
        .SData({SRequest.AwAddr, SRequest.AwSize, SRequest.AwBurst, SRequest.AwLen}),
        .MClk(MClk), .MResetN(MResetN),
        .MValid(MRequest.AwValid), .MReady(MResponse.AwReady),
        .MData({MRequest.AwAddr, MRequest.AwSize, MRequest.AwBurst, MRequest.AwLen})
    );
    AsyncFifo #(.Width(33)) UW (
        .SClk(SClk), .SResetN(SResetN),
        .SValid(SRequest.WValid), .SReady(SResponse.WReady),
        .SData({SRequest.WData, SRequest.WLast}),
        .MClk(MClk), .MResetN(MResetN),
        .MValid(MRequest.WValid), .MReady(MResponse.WReady),
        .MData({MRequest.WData, MRequest.WLast})
    );
    AsyncFifo #(.Width(2)) UB (
        .SClk(MClk), .SResetN(MResetN),
        .SValid(MResponse.BValid), .SReady(MRequest.BReady), .SData(MResponse.BResp),
        .MClk(SClk), .MResetN(SResetN),
        .MValid(SResponse.BValid), .MReady(SRequest.BReady), .MData(SResponse.BResp)
    );
    AsyncFifo #(.Width(45)) UAr (
        .SClk(SClk), .SResetN(SResetN),
        .SValid(SRequest.ArValid), .SReady(SResponse.ArReady),
        .SData({SRequest.ArAddr, SRequest.ArSize, SRequest.ArBurst, SRequest.ArLen}),
        .MClk(MClk), .MResetN(MResetN),
        .MValid(MRequest.ArValid), .MReady(MResponse.ArReady),
        .MData({MRequest.ArAddr, MRequest.ArSize, MRequest.ArBurst, MRequest.ArLen})
    );
    AsyncFifo #(.Width(35)) UR (
        .SClk(MClk), .SResetN(MResetN),
        .SValid(MResponse.RValid), .SReady(MRequest.RReady),
        .SData({MResponse.RData, MResponse.RResp, MResponse.RLast}),
        .MClk(SClk), .MResetN(SResetN),
        .MValid(SResponse.RValid), .MReady(SRequest.RReady),
        .MData({SResponse.RData, SResponse.RResp, SResponse.RLast})
    );
endmodule

`default_nettype wire
