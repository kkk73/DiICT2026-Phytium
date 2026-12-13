// 行为级SPI SDHC卡，用于检查真实M0发送的命令及加载路径，不参与综合。
module SdCardModel #(
    parameter int Fault = 0,
    parameter int ImageBytes = 262656
) (
    input  logic ResetN,
    input  logic SdClk,
    input  logic SdCsN,
    input  logic SdMosi,
    output logic SdMiso
);
    byte unsigned Image [0:ImageBytes-1];
    byte unsigned Reply[$];
    byte unsigned Command [0:5];
    byte unsigned Incoming = 0, Outgoing = 255;
    int Bits = 0, CommandBytes = 0, Attempts = 0, BlocksRead = 0, Initialisations = 0;
    bit Idle = 1;
    string ImagePath;
    initial begin
        if (!$value$plusargs("SdImage=%s", ImagePath)) $fatal(1,"SdImage required");
        $readmemh(ImagePath, Image);
    end
    function automatic logic [15:0] Crc16(input logic [15:0] Previous, input byte unsigned Value);
        logic [15:0] Next;
        Next = Previous ^ {Value,8'd0};
        repeat (8) Next = Next[15] ? (Next << 1)^16'h1021 : Next << 1;
        return Next;
    endfunction
    task automatic HandleCommand;
        int Number;
        logic [31:0] Argument;
        logic [15:0] Crc;
        Number = int'(Command[0]&8'h3f);
        Argument = {Command[1],Command[2],Command[3],Command[4]};
        case (Number)
            0: begin
                if (Command[5] != 8'h95) $fatal(1,"CMD0 CRC");
                Idle = 1; Attempts = 0; Initialisations++; Reply.push_back(1);
            end
            8: begin
                if (Command[5] != 8'h87 || Argument != 32'h1aa) $fatal(1,"CMD8 argument/CRC");
                Reply.push_back(1); Reply.push_back(0); Reply.push_back(0);
                Reply.push_back(1); Reply.push_back(8'haa);
            end
            55: Reply.push_back(Idle ? 1 : 0);
            41: begin
                if (Argument != 32'h40000000) $fatal(1,"ACMD41 HCS");
                Attempts++;
                if (Attempts >= 3) Idle = 0;
                Reply.push_back(Idle ? 1 : 0);
            end
            58: begin
                Reply.push_back(0); Reply.push_back(Fault == 2 ? 8'h80 : 8'hc0);
                Reply.push_back(8'hff); Reply.push_back(8'h80); Reply.push_back(0);
            end
            17: begin
                if (Idle || Argument >= ImageBytes/512) $fatal(1,"invalid block address %0d",Argument);
                BlocksRead++;
                Reply.push_back(0); Reply.push_back(255); Reply.push_back(255);
                if (Fault != 5) begin
                    Reply.push_back(Fault == 3 ? 8'h0b : 8'hfe);
                    Crc = 0;
                    for (int Index=0;Index<512;Index++) begin
                        Reply.push_back(Image[int'(Argument)*512+Index]);
                        Crc = Crc16(Crc,Image[int'(Argument)*512+Index]);
                    end
                    if (Fault == 4 || (Fault == 6 && Argument != 0)) Crc ^= 16'd1;
                    Reply.push_back(Crc[15:8]); Reply.push_back(Crc[7:0]);
                end
            end
            default: $fatal(1,"unexpected SD command %0d; write commands are forbidden", Number);
        endcase
    endtask
    always @(posedge SdClk or posedge SdCsN or negedge ResetN) begin
        if (!ResetN) begin
            Bits=0;CommandBytes=0;Incoming=0;Idle=1;Attempts=0;BlocksRead=0;Initialisations=0;Reply.delete();
        end else if (SdCsN) begin
            Bits=0;CommandBytes=0;Incoming=0;Reply.delete();
        end else if (Fault != 1) begin
            Incoming={Incoming[6:0],SdMosi};
            if (Bits==7) begin
                Bits=0;
                if (CommandBytes!=0 || Incoming[7:6]==2'b01) begin
                    Command[CommandBytes]=Incoming;
                    CommandBytes++;
                    if (CommandBytes==6) begin CommandBytes=0;HandleCommand();end
                end
            end else Bits++;
        end
    end
    always @(negedge SdClk or posedge SdCsN or negedge ResetN) begin
        if (!ResetN || SdCsN || Fault==1) begin SdMiso=1;Outgoing=255;end
        else begin
            if (Bits==0) begin
                if (Reply.size()!=0) Outgoing=Reply.pop_front();
                else Outgoing=255;
            end
            SdMiso=Outgoing[7-Bits];
        end
    end
endmodule
