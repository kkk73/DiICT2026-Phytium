`default_nettype none

// 一组八路滤波结果组成一个 UDP/IPv4 包，GMII 每拍发送一个字节。
// 目的 MAC/IP 由软件配置；本实现主动发送，不依赖收到回显请求。
module UdpTransmitter #(parameter bit EnableConsole = 1'b0) (
    input  logic                Clk,
    input  logic                ResetN,
    input  logic                SValid,
    output logic                SReady,
    input  logic        [175:0] SData,
    input  logic        [175:0] ConfigData,
    output logic                TxValid,
    output logic        [7:0]   TxData,
    output logic                Done
);
    typedef enum logic [2:0] {Idle, Preamble, Body, Checksum, Gap} StateType;
    StateType State;
    logic [175:0] Frame, Address;
    logic [6:0] Index;
    logic [31:0] Crc;
    logic [15:0] IpChecksum;
    logic [16:0] SourceIpSum, DestinationIpSum, HeaderFold;
    logic [18:0] HeaderSum;
    logic [7:0] BodyData;
    wire IsConsole = EnableConsole && Frame[143:136] == 0;

    function automatic logic [31:0] CrcNext(input logic [31:0] Previous, input logic [7:0] ByteData);
        logic [31:0] Value;
        Value = Previous ^ {24'd0, ByteData};
        for (int Bit = 0; Bit < 8; Bit++)
            Value = Value[0] ? (Value >> 1) ^ 32'hedb88320 : Value >> 1;
        return Value;
    endfunction

    // Frame保存组号、通道、饱和标志和八路结果，载荷前面增加FIR1标记。

    always_comb begin
        BodyData = 0;
        if (Index < 6)
            BodyData = Address[127 - int'(Index)*8 -: 8];
        else if (Index < 12)
            BodyData = Address[175 - (int'(Index)-6)*8 -: 8];
        else begin
            case (Index)
                12: BodyData = 8'h08;
                13: BodyData = 8'h00;
                14: BodyData = 8'h45;
                15: BodyData = 8'h00;
                16: BodyData = 8'h00;
                17: BodyData = 8'd56;
                18: BodyData = Frame[159:152];
                19: BodyData = Frame[151:144];
                20: BodyData = 8'h40;
                21: BodyData = 8'h00;
                22: BodyData = 8'h40;
                23: BodyData = 8'h11;
                24: BodyData = IpChecksum[15:8];
                25: BodyData = IpChecksum[7:0];
                26,27,28,29: BodyData = Address[79 - (int'(Index)-26)*8 -: 8];
                30,31,32,33: BodyData = Address[47 - (int'(Index)-30)*8 -: 8];
                34,36: BodyData = Address[15:8];
                35,37: BodyData = Address[7:0];
                38: BodyData = 0;
                39: BodyData = 8'd36;
                40,41: BodyData = 0; // IPv4 UDP 校验和未启用，Ethernet FCS 始终计算。
                42: BodyData = IsConsole ? "L" : "F";
                43: BodyData = IsConsole ? "O" : "I";
                44: BodyData = IsConsole ? "G" : "R";
                45: BodyData = "1";
                46,47,48,49: BodyData = Frame[175 - (int'(Index)-46)*8 -: 8];
                50: BodyData = IsConsole ? Frame[135:128] : Frame[143:136];
                51: BodyData = IsConsole ? 8'd0 : Frame[135:128];
                52,53: BodyData = 0;
                default: if (Index >= 54 && Index < 70)
                    BodyData = Frame[127 - (int'(Index)-54)*8 -: 8];
            endcase
        end
    end

    assign SReady = State == Idle;
    assign TxValid = State inside {Preamble, Body, Checksum};

    always_comb begin
        TxData = 0;
        case (State)
            Preamble: TxData = Index == 7 ? 8'hd5 : 8'h55;
            Body: TxData = BodyData;
            Checksum: TxData = ~Crc[8*int'(Index) +: 8];
            default: TxData = 0;
        endcase
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            State <= Idle;
            Index <= 0;
            Crc <= '1;
            Frame <= 0;
            Address <= 0;
            IpChecksum <= 0;
            SourceIpSum <= 0;
            DestinationIpSum <= 0;
            HeaderSum <= 0;
            HeaderFold <= 0;
            Done <= 1'b0;
        end else begin
            Done <= 1'b0;
            case (State)
                Idle: if (SValid) begin
                    Frame <= SData;
                    Address <= ConfigData;
                    State <= Preamble;
                    Index <= 0;
                    Crc <= '1;
                end
                Preamble: begin
                    // 用发送前导码的时间计算校验和，分拍加法不增加包间等待。
                    case (Index)
                        0: begin
                            SourceIpSum <= {1'b0, Address[79:64]} + {1'b0, Address[63:48]};
                            DestinationIpSum <= {1'b0, Address[47:32]} + {1'b0, Address[31:16]};
                        end
                        1: HeaderSum <= (19'h0c549 + {3'd0, Frame[159:144]}) +
                                        ({2'd0, SourceIpSum} + {2'd0, DestinationIpSum});
                        2: HeaderFold <= {1'b0, HeaderSum[15:0]} + {14'd0, HeaderSum[18:16]};
                        3: IpChecksum <= ~(HeaderFold[15:0] + {15'd0, HeaderFold[16]});
                        default: begin end
                    endcase
                    if (Index == 7) begin
                        State <= Body;
                        Index <= 0;
                    end else Index <= Index + 1'b1;
                end
                Body: begin
                    Crc <= CrcNext(Crc, BodyData);
                    if (Index == 69) begin
                        State <= Checksum;
                        Index <= 0;
                    end else Index <= Index + 1'b1;
                end
                Checksum: if (Index == 3) begin
                    State <= Gap;
                    Index <= 0;
                    Done <= 1'b1;
                end else Index <= Index + 1'b1;
                Gap: if (Index == 11) begin
                    State <= Idle;
                    Index <= 0;
                end else Index <= Index + 1'b1;
                default: State <= Idle;
            endcase
        end
    end

endmodule

`default_nettype wire
