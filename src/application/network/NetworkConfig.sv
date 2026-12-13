`default_nettype none

// 源端保存整组配置直到目标确认；目标同步请求，再一次锁存稳定的数据。
module NetworkConfig (
    input  logic                Clk,
    input  logic                ResetN,
    input  logic                Commit,
    output logic                Ready,
    input  logic        [175:0] ConfigData,
    input  logic                NetClk,
    input  logic                NetResetN,
    output logic        [175:0] NetConfig
);
    localparam logic [175:0] DefaultConfig = {
        48'h001122334455, 48'hffffffffffff, 32'hc0a80004, 32'hc0a800ff, 16'd8080
    };
    logic [175:0] HoldData;
    logic Request, Ack;
    (* ASYNC_REG = "TRUE" *) logic AckMeta, AckSync, RequestMeta, RequestSync;

    assign Ready = Request == AckSync;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Request <= 1'b0;
            AckMeta <= 1'b0;
            AckSync <= 1'b0;
            HoldData <= DefaultConfig;
        end else begin
            AckMeta <= Ack;
            AckSync <= AckMeta;
            if (Commit && Ready) begin
                HoldData <= ConfigData;
                Request <= !Request;
            end
        end
    end

    always_ff @(posedge NetClk or negedge NetResetN) begin
        if (!NetResetN) begin
            RequestMeta <= 1'b0;
            RequestSync <= 1'b0;
            Ack <= 1'b0;
            NetConfig <= DefaultConfig;
        end else begin
            RequestMeta <= Request;
            RequestSync <= RequestMeta;
            if (RequestSync != Ack) begin
                NetConfig <= HoldData;
                Ack <= RequestSync;
            end
        end
    end

endmodule

`default_nettype wire
