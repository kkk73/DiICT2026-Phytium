#include "CommandText.h"

/* ARMv6-M没有硬件除法；不引入工具链中可能属于ARM指令集的除法例程。 */
uint32_t DivideUnsigned(uint32_t Numerator, uint32_t Denominator)
{
    uint32_t Quotient = 0, Remainder = 0;
    if (Denominator == 0) return 0;
    for (int Bit = 31; Bit >= 0; Bit--) {
        uint32_t Carry = Remainder >> 31;
        Remainder = (Remainder << 1) | ((Numerator >> Bit) & 1u);
        if (Carry || Remainder >= Denominator) {
            Remainder -= Denominator;
            Quotient |= 1u << Bit;
        }
    }
    return Quotient;
}
void TextReset(ReplyText *Reply) { Reply->Used = 0; Reply->Data[0] = 0; }
void TextAdd(ReplyText *Reply, const char *Text)
{
    while (*Text && Reply->Used < ReplyCapacity - 1u) Reply->Data[Reply->Used++] = *Text++;
    Reply->Data[Reply->Used] = 0;
}
void TextUnsigned(ReplyText *Reply, uint32_t Value)
{
    char Digits[11]; uint32_t Count = 0;
    do {
        uint32_t Next = DivideUnsigned(Value, 10);
        Digits[Count++] = (char)('0' + Value - Next * 10u);
        Value = Next;
    } while (Value);
    while (Count) { char One[2] = {Digits[--Count], 0}; TextAdd(Reply, One); }
}
void TextSigned(ReplyText *Reply, int32_t Value)
{
    if (Value < 0) { TextAdd(Reply, "-"); TextUnsigned(Reply, 0u - (uint32_t)Value); }
    else TextUnsigned(Reply, (uint32_t)Value);
}
static char Upper(char Byte) { return Byte >= 'a' && Byte <= 'z' ? (char)(Byte - 32) : Byte; }
int TextEqual(const char *Left, const char *Right)
{
    while (*Left && Upper(*Left) == Upper(*Right)) { Left++; Right++; }
    return Upper(*Left) == Upper(*Right);
}
int ReadInteger(const char **Text, int32_t *Value)
{
    const char *Input = *Text; uint32_t Magnitude = 0;
    while (*Input == ' ') Input++;
    int Negative = *Input == '-';
    if (*Input == '-' || *Input == '+') Input++;
    if (*Input < '0' || *Input > '9') return 0;
    uint32_t Maximum = Negative ? 2147483648u : 2147483647u;
    while (*Input >= '0' && *Input <= '9') {
        uint32_t Digit = (uint32_t)(*Input++ - '0');
        if (Magnitude > 214748364u || (Magnitude == 214748364u && Digit > Maximum - 2147483640u)) return 0;
        Magnitude = Magnitude * 10u + Digit;
    }
    *Value = Negative ? (int32_t)(0u - Magnitude) : (int32_t)Magnitude;
    *Text = Input;
    return 1;
}
int ReadValues(const char *Text, int32_t *Values, uint32_t Capacity)
{
    uint32_t Count = 0;
    while (*Text == ' ') Text++;
    if (!*Text) return 0;
    for (;;) {
        if (Count == Capacity || !ReadInteger(&Text, &Values[Count++])) return -1;
        while (*Text == ' ') Text++;
        if (!*Text) return (int)Count;
        if (*Text++ != ',') return -1;
    }
}
