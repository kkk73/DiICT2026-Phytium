`default_nettype none

// 仅接收控制端口的无分片IPv4 UDP。完整FCS和校验和通过后才发布命令。
// 一条命令最多192字节；邮箱忙时整帧丢弃，由电脑按请求号重试。
module UdpReceiver #(
    parameter logic [47:0] LocalMac = 48'h001122334455,
    parameter logic [31:0] LocalIp = 32'hc0a80004,
    parameter logic [15:0] LocalPort = 16'd8081
) (
    input  logic        Clk,
    input  logic        ResetN,
    input  logic        RxValid,
    input  logic        RxError,
    input  logic [7:0]  RxData,
    input  logic        Available,
    output logic        PayloadWrite,
    output logic [7:0]  PayloadAddr,
    output logic [7:0]  PayloadData,
    output logic        PacketValid,
    output logic [7:0]  PacketLength
);
    logic Receiving, AcceptFrame, BadFrame;
    logic [3:0] Preamble;
    logic [15:0] Index;
    logic [7:0] Previous, IpFormat, Protocol, Ttl;
    logic [47:0] DestinationMac;
    logic [15:0] EtherType, IpLength, Fragment, DestinationPort, UdpLength, UdpChecksum;
    logic [31:0] DestinationIp, Crc;
    logic [19:0] IpSum;
    logic [23:0] UdpSum;
    logic HeaderGood;

    function automatic logic [31:0] NextCrc(input logic [31:0] Value, input logic [7:0] Byte);
        logic [31:0] Work;
        Work = Value ^ {24'd0, Byte};
        for (int Bit = 0; Bit < 8; Bit++)
            Work = (Work >> 1) ^ (Work[0] ? 32'hedb88320 : 32'd0);
        return Work;
    endfunction

    function automatic logic [15:0] Fold(input logic [31:0] Sum);
        logic [31:0] Work;
        Work = {16'd0, Sum[15:0]} + {16'd0, Sum[31:16]};
        Work = {16'd0, Work[15:0]} + {16'd0, Work[31:16]};
        return Work[15:0];
    endfunction

    assign HeaderGood = (DestinationMac == LocalMac || DestinationMac == 48'hffffffffffff) &&
                        EtherType == 16'h0800 && IpFormat == 8'h45 && Protocol == 17 && Ttl != 0 &&
                        (Fragment & 16'hbfff) == 0 && DestinationPort == LocalPort &&
                        (DestinationIp == LocalIp || DestinationIp == 32'hc0a800ff || DestinationIp == 32'hffffffff) &&
                        UdpLength > 8 && UdpLength <= 200 && IpLength == UdpLength + 20;
    assign PayloadWrite = Receiving && RxValid && AcceptFrame && !BadFrame && HeaderGood &&
                          Index >= 42 && Index < 16'd34 + UdpLength;
    assign PayloadAddr = 8'(Index - 42);
    assign PayloadData = RxData;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Receiving <= 0;
            AcceptFrame <= 0;
            BadFrame <= 0;
            Preamble <= 0;
            Index <= 0;
            Previous <= 0;
            IpFormat <= 0;
            Protocol <= 0;
            Ttl <= 0;
            DestinationMac <= 0;
            EtherType <= 0;
            IpLength <= 0;
            Fragment <= 0;
            DestinationPort <= 0;
            UdpLength <= 0;
            UdpChecksum <= 0;
            DestinationIp <= 0;
            Crc <= '1;
            IpSum <= 0;
            UdpSum <= 0;
            PacketValid <= 0;
            PacketLength <= 0;
        end else begin
            PacketValid <= 0;
            if (!Receiving) begin
                if (!RxValid || RxError) Preamble <= 0;
                else if (RxData == 8'h55) begin
                    if (Preamble < 7) Preamble <= Preamble + 1'b1;
                end else begin
                    Preamble <= 0;
                    if (Preamble == 7 && RxData == 8'hd5) begin
                        Receiving <= 1;
                        AcceptFrame <= Available;
                        BadFrame <= 0;
                        Index <= 0;
                        Crc <= '1;
                        IpSum <= 0;
                        UdpSum <= 0;
                    end
                end
            end else if (RxValid) begin
                Previous <= RxData;
                if (Index < 512) Index <= Index + 1'b1;
                else BadFrame <= 1;
                if (RxError) BadFrame <= 1;
                Crc <= NextCrc(Crc, RxData);
                if (Index < 6) DestinationMac <= {DestinationMac[39:0], RxData};
                if (Index == 12 || Index == 13) EtherType <= {EtherType[7:0], RxData};
                if (Index == 14) IpFormat <= RxData;
                if (Index == 16 || Index == 17) IpLength <= {IpLength[7:0], RxData};
                if (Index == 20 || Index == 21) Fragment <= {Fragment[7:0], RxData};
                if (Index == 22) Ttl <= RxData;
                if (Index == 23) Protocol <= RxData;
                if (Index >= 30 && Index <= 33) DestinationIp <= {DestinationIp[23:0], RxData};
                if (Index == 36 || Index == 37) DestinationPort <= {DestinationPort[7:0], RxData};
                if (Index == 38 || Index == 39) UdpLength <= {UdpLength[7:0], RxData};
                if (Index == 40 || Index == 41) UdpChecksum <= {UdpChecksum[7:0], RxData};
                if (Index >= 14 && Index <= 33 && Index[0])
                    IpSum <= IpSum + {4'd0, Previous, RxData};
                // 收头时就累加UDP伪头，帧末只需折叠进位，避免一次串接六个加法器。
                if (Index >= 26 && Index <= 33 && Index[0])
                    UdpSum <= UdpSum + {8'd0, Previous, RxData};
                else if (Index == 34) UdpSum <= UdpSum + 24'd17;
                else if (Index >= 35 && (Index < 42 || Index < 16'd34 + UdpLength)) begin
                    if (Index[0]) begin
                        // UDP长度在伪头和UDP头中各出现一次。
                        if (Index == 39) UdpSum <= UdpSum + {7'd0, Previous, RxData, 1'b0};
                        else UdpSum <= UdpSum + {8'd0, Previous, RxData};
                    end else if (Index >= 42 && Index == 16'd33 + UdpLength)
                        UdpSum <= UdpSum + {8'd0, RxData, 8'd0};
                end
            end else begin
                Receiving <= 0;
                Preamble <= 0;
                if (AcceptFrame && !BadFrame && HeaderGood && Crc == 32'hdebb20e3 &&
                    Index == (IpLength < 46 ? 16'd64 : IpLength + 18) && Fold({12'd0, IpSum}) == 16'hffff &&
                    (UdpChecksum == 0 || Fold({8'd0, UdpSum}) == 16'hffff)) begin
                    PacketValid <= 1;
                    PacketLength <= 8'(UdpLength - 8);
                end
            end
        end
    end
endmodule
`default_nettype wire
