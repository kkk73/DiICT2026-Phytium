#ifndef CommandTextHeader
#define CommandTextHeader
#include <stdint.h>
enum { CommandCapacity = 192, ReplyCapacity = 512 };
typedef struct { char Data[ReplyCapacity]; uint32_t Used; } ReplyText;
void TextReset(ReplyText *Reply);
void TextAdd(ReplyText *Reply, const char *Text);
void TextUnsigned(ReplyText *Reply, uint32_t Value);
void TextSigned(ReplyText *Reply, int32_t Value);
int TextEqual(const char *Left, const char *Right);
int ReadInteger(const char **Text, int32_t *Value);
int ReadValues(const char *Text, int32_t *Values, uint32_t Capacity);
uint32_t DivideUnsigned(uint32_t Numerator, uint32_t Denominator);
#endif
