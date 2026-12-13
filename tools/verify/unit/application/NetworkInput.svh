// 由测试端独立组Ethernet/IPv4/UDP帧，包含FCS；不调用DUT内的函数。
byte unsigned InputBytes[$];
function automatic logic [15:0] InputChecksum(input int First, input int Count);
    int unsigned Sum;
    Sum = 0;
    for (int Index = 0; Index < Count; Index += 2)
        Sum += (int'(InputBytes[First + Index]) << 8) |
               (Index + 1 < Count ? int'(InputBytes[First + Index + 1]) : 0);
    while ((Sum >> 16) != 0) Sum = (Sum & 65535) + (Sum >> 16);
    return ~16'(Sum);
endfunction

task automatic InputWord(input int unsigned Word);
    InputBytes.push_back(8'(Word >> 8));
    InputBytes.push_back(8'(Word));
endtask

task automatic MakeInput(input string Text, input int Fault = 0);
    int unsigned Sum;
    int Last;
    logic [31:0] Crc;
    logic [15:0] Check;
    InputBytes.delete();
    repeat (6) InputBytes.push_back(8'hff);
    for (int Index = 0; Index < 6; Index++) InputBytes.push_back(8'(Index + 2));
    InputWord(32'h0800);
    InputWord(32'h4500); InputWord(28 + Text.len()); InputWord(1);
    InputWord(Fault == 4 ? 32'h2000 : 0); InputWord(32'h4011); InputWord(0);
    InputWord(32'hc0a8); InputWord(32'h0064); InputWord(32'hc0a8); InputWord(32'h00ff);
    Check = InputChecksum(14, 20);
    InputBytes[24] = Check[15:8]; InputBytes[25] = Check[7:0];
    InputWord(40000); InputWord(Fault == 3 ? 9999 : 8081);
    InputWord(8 + Text.len()); InputWord(0);
    for (int Index = 0; Index < Text.len(); Index++) InputBytes.push_back(Text.getc(Index));
    // UDP伪头与UDP内容分开求和，奇数字节在校验和中补0。
    Sum = 32'hc0a8 + 32'h0064 + 32'hc0a8 + 32'h00ff + 17 + 8 + Text.len();
    Sum += int'(16'(~InputChecksum(34, 8 + Text.len())));
    while ((Sum >> 16) != 0) Sum = (Sum & 65535) + (Sum >> 16);
    Check = ~16'(Sum);
    if (Check == 0) Check = '1;
    InputBytes[40] = Check[15:8]; InputBytes[41] = Check[7:0];
    if (Fault == 2) InputBytes[24] ^= 1;
    if (Fault == 5) InputBytes[41] ^= 1;
    while (InputBytes.size() < 60) InputBytes.push_back(0);
    Crc = '1;
    foreach (InputBytes[Index]) begin
        for (int Bit = 0; Bit < 8; Bit++) begin
            if (Crc[0] ^ InputBytes[Index][Bit]) Crc = (Crc >> 1) ^ 32'hedb88320;
            else Crc = Crc >> 1;
        end
    end
    Crc = ~Crc;
    for (int Index = 0; Index < 4; Index++) InputBytes.push_back(8'(Crc >> (8 * Index)));
    Last = InputBytes.size() - 1;
    if (Fault == 1) InputBytes[Last] ^= 1;
endtask

task automatic SendInput(input string Text, input int Fault = 0);
    MakeInput(Text, Fault);
    @(negedge RxClk); RxValid = 1;
    repeat (7) begin RxData = 8'h55; @(negedge RxClk); end
    RxData = 8'hd5; @(negedge RxClk);
    foreach (InputBytes[Index]) begin RxData = InputBytes[Index]; @(negedge RxClk); end
    RxValid = 0; RxData = 0;
    repeat (16) @(negedge RxClk);
endtask
