// 数据BRAM专用AXI通路，独立于CPU/寄存器的32-bit总线。
// 统一容纳128-bit；64-bit配置的高64位恒零，由综合删除。
package WideTypes;
    typedef struct packed {
        logic         AwValid;
        logic [31:0]  AwAddr;
        logic [2:0]   AwSize;
        logic [1:0]   AwBurst;
        logic [7:0]   AwLen;
        logic         WValid;
        logic [127:0] WData;
        logic         WLast;
        logic         BReady;
        logic         ArValid;
        logic [31:0]  ArAddr;
        logic [2:0]   ArSize;
        logic [1:0]   ArBurst;
        logic [7:0]   ArLen;
        logic         RReady;
    } RequestT;
    typedef struct packed {
        logic         AwReady;
        logic         WReady;
        logic         BValid;
        logic [1:0]   BResp;
        logic         ArReady;
        logic         RValid;
        logic [127:0] RData;
        logic [1:0]   RResp;
        logic         RLast;
    } ResponseT;
endpackage
