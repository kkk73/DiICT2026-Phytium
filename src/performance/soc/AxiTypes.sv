// 将本工程不带 ID/WSTRB 的 AXI 信号按方向成组，时序仍遵守五个独立通道。
package AxiTypes;
    typedef struct packed {
        logic        AwValid;
        logic [31:0] AwAddr;
        logic [2:0]  AwSize;
        logic [1:0]  AwBurst;
        logic [7:0]  AwLen;
        logic        WValid;
        logic [31:0] WData;
        logic        WLast;
        logic        BReady;
        logic        ArValid;
        logic [31:0] ArAddr;
        logic [2:0]  ArSize;
        logic [1:0]  ArBurst;
        logic [7:0]  ArLen;
        logic        RReady;
    } RequestT;

    typedef struct packed {
        logic        AwReady;
        logic        WReady;
        logic        BValid;
        logic [1:0]  BResp;
        logic        ArReady;
        logic        RValid;
        logic [31:0] RData;
        logic [1:0]  RResp;
        logic        RLast;
    } ResponseT;
endpackage
